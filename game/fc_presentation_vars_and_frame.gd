extends "fc_presentation_console_vars.gd"

const FcLoadTimeline := preload("fc_load_timeline.gd")
const FcGrenadeSounds := preload("fc_grenade_sounds.gd")

## Once a frame, with where the camera is and which way it is looking.
func present(delta: float, eye: Vector3, forward: Vector3) -> void:
	audio.listener_position = eye
	fx.viewer_position = eye
	fx.viewer_forward = forward
	fx.advance(delta)
	blood.advance(delta)


## The camera offset to add this frame, which the rig applies and this does not. gs-spectate's
## rule: it computes a transform and touches no camera. One implementation then serves the play rig,
## a spectator's, and a headless suite with no camera at all.
func camera_shake() -> Vector3:
	return fx.shake.offset()


func camera_roll() -> float:
	return fx.shake.roll()


## Whether something on screen owns the keyboard right now. Movement must not read while somebody
## types (the chat box is the same bug as a console, for everybody).
func swallows_input() -> bool:
	if console != null and console.is_open():
		return true
	if console_panel != null and console_panel.has_keyboard_focus():
		return true

	return chat_window != null and chat_window.is_open()


## A transform at [param at] whose -Z points along [param direction]. What every effect scene here
## is built against: a muzzle flash sprays along -Z, a spark flies back up +Z toward whoever fired,
## and the bullet hole's decal projects along -Z.
static func facing(at: Vector3, direction: Vector3) -> Transform3D:
	var forward := direction.normalized() if direction.length_squared() > 0.0 else Vector3.FORWARD
	# Straight up or down has no yaw to keep; any other up vector will do. 4.7's
	# `looking_at` copes with a parallel one too, with an engine WARNING per shot.
	var up := Vector3.RIGHT if absf(forward.dot(Vector3.UP)) > 0.99 else Vector3.UP
	return Transform3D(Basis.looking_at(forward, up), at)


## One tick of the local player's weapon use: a flash per shot, a spark and a hole per impact, and
## the hit marker. [b]The flash is pushed out in front of the eye.[/b] A shot starts at the view,
## and a flash drawn there is drawn around the camera.
func on_used(outcome: GSWeaponOutcome, weapon_draws: bool = false) -> void:
	if outcome == null or not outcome.used:
		return
	FcLoadTimeline.first_use("shot")

	for shot in outcome.shots:
		if not weapon_draws:
			var aim := facing(shot.origin, shot.direction)
			var muzzle := aim.translated_local(MUZZLE_OFFSET)
			# The weapon's id rather than a slot number. A slot is where a player put
			# something; an id is what it is, and a sound catalogue keyed on a slot would
			# play the rifle whenever anybody put a shotgun in slot one.
			var weapon_id: StringName = shot.weapon_id if shot.weapon_id != &"" else &"rifle"
			on_fired(weapon_id, muzzle, true)

		# Impacts are a list because a shotgun is one shot with several of them, and one impact sound for eight pellets sounds like a rifle. Each faces along the aim, not along its own pellet (the pellet directions are not kept per impact).
		# [b]With the weapon drawing its own shot, only the hole is this layer's:[/b] fc-weapons' `AwShotFx` draws the flash, tracer, spark and report.
		# An impact on a sky brush is open sky to the player: no hole, spark or sound (cp-orange-x3's specks in the clouds). Hit results are untouched.
		var space := _space()
		for at in shot.impacts:
			if FcBspMap.on_sky(space, at, shot.direction):
				continue
			if weapon_draws:
				FcHoleSizes.fit(fx.spawn_decal(&"bullet_hole", facing(at, shot.direction)), shot.weapon_id)
			else:
				on_impact(facing(at, shot.direction), false, shot.weapon_id)

		fx.spawn_penetration_decals(without_sky(space, shot.penetrations, shot.direction))
		fx.spawn_ricochet_decals(without_sky(space, shot.ricochets, shot.direction))

		# No hit marker here. `shot.damages` is this client's PREDICTION of what its shot
		# did, and the server may refuse it (a lag-compensated miss, a protected spawn);
		# the marker and its sound wait for the server's HIT ([method on_hit_confirmed]).


## [param marks] (a shot's penetrations or ricochets) without the entries that touch a sky brush: a wall's exit face or a bounce on the sky takes no mark either.
static func without_sky(space: PhysicsDirectSpaceState3D, marks: Array, direction: Vector3) -> Array:
	var kept := []
	for m: Variant in marks:
		var d := m as Dictionary
		var on := false
		for key: String in ["entry", "exit", "point"]:
			if d != null and d.has(key) and FcBspMap.on_sky(space, d[key], direction):
				on = true
		if not on:
			kept.append(m)
	return kept


## The physics this presentation's world answers queries from, or null outside the tree.
func _space() -> PhysicsDirectSpaceState3D:
	if not is_inside_tree():
		return null
	var world := get_viewport().find_world_3d()
	return world.direct_space_state if world != null else null


func on_fired(weapon_id: StringName, muzzle: Transform3D, mine: bool) -> void:
	var layered := shots != null and SHOT_CLASS.has(weapon_id) and shots.fire(StringName("shot_%s" % SHOT_CLASS[weapon_id]), muzzle.origin).ok
	if not layered:
		audio.play_at(StringName("fire_%s" % weapon_id), muzzle.origin)
	fx.spawn(&"muzzle_flash", muzzle)
	if mine:
		# Only your own weapon kicks the camera. Somebody else's rifle going off beside
		# you is a sound and a flash; shaking for it would make a crowded room unplayable.
		fx.shake.add(0.08)


## The sound id of [param weapon_id]'s detonation; the stock blast here, a grenade's own recording in the sound layer below.
func _blast_sound(_weapon_id: StringName) -> StringName:
	return EXPLOSION


## A rocket or a grenade went off at [param at]; [param eye] is where this client's
## camera is, for how hard it shakes. Everybody's, the local player's own included. [param weapon_id] is the
## grenade or launcher that went off; a grenade with a recording of its own is heard as that.
func on_explosion(at: Vector3, eye: Vector3, weapon_id: StringName = &"") -> void:
	var sound := _blast_sound(weapon_id)
	audio.play_at(sound if audio.catalogue.find(sound) != null else EXPLOSION, at)
	fx.spawn(EXPLOSION, Transform3D(Basis.IDENTITY, at))

	var near := 1.0 - clampf(eye.distance_to(at) / EXPLOSION_SHAKE_RANGE, 0.0, 1.0)
	if near > 0.0:
		fx.shake.add(EXPLOSION_SHAKE * near * near)


## The blast concussed you ([param strength] 0 to 1): your ears ring.
func on_concussed(strength: float) -> void:
	if strength > 0.15:
		audio.play(FcGrenadeSounds.RING, strength)


func on_grenade_thrown(at: Vector3) -> void:
	audio.play_at(FcGrenadeSounds.PIN, at)


## A grenade knocked into [param surface] at [param heard] m/s, or (below 0) rolls over it at that speed.
func on_grenade_knock(at: Vector3, surface: StringName, heard: float) -> void:
	var rolling := heard < 0.0
	var loud := clampf(absf(heard) / (6.0 if rolling else 8.0), 0.12, 0.7 if rolling else 1.0)
	audio.play_at(FcGrenadeSounds.id_of(surface, rolling), at, loud)


## A launcher fired at [param muzzle] (its -Z is the way the round flies): the blast out of the back of the tube.
func on_backblast(muzzle: Transform3D) -> void:
	fx.spawn(&"backblast", muzzle.translated(muzzle.basis.z * BACKBLAST_TUBE))


func on_impact(at: Transform3D, on_player: bool, weapon_id: StringName = &"") -> void:
	# Checked decal first: a miss's endpoint is open air, and a spark there floats too.
	if not on_player:
		var hole := fx.spawn_decal(&"bullet_hole", at)
		if hole == null:
			return
		FcHoleSizes.fit(hole, weapon_id)
	audio.play_at(&"impact", at.origin)
	# On a moving body (a prop, a platform) the spark rides along; on the world it is a plain spawn.
	# (spawn_on_surface is gs_fx level 11; a shell pinned lower keeps the plain spawn.)
	if on_player or not fx.has_method(&"spawn_on_surface"):
		var _plain := fx.spawn(&"impact_spark", at)
	else:
		var _spark := fx.spawn_on_surface(&"impact_spark", at)


## A map-vote cue from the server. Empty is silence, and an id this catalogue does not
## have is gs-audio's silent refusal rather than an error: a server configured with a
## sound set this client was not built with should cost a noise, not a log line per second.
func on_vote_cue(id: StringName) -> int:
	if id == &"" or audio == null:
		return 0

	return audio.play(id)


## The server confirmed a hit on [param victim]: blood on the surface behind it, seen from [param eye].
func on_body_hit(victim: int, point: Vector3, eye: Vector3) -> void:
	var _splat := blood.on_body_hit(victim, point, eye)


## A kill's medals: the announcer says them in turn (the HUD staggers their popups).
func on_medals(medals: Array) -> void:
	for medal in medals:
		# The announcer's lines (first blood, headshot, the multi kills) replace these medals' own cues.
		if not ANNOUNCED_MEDALS.has(int(medal)):
			announcer.request_cue(FcAwards.medal_sound(int(medal)), Time.get_ticks_msec() * 0.001)


## A head stomp at [param at]: the configured sound and effect, heard and seen by everybody.
func on_stomp(at: Vector3, sound: StringName, effect: StringName) -> void:
	if audio != null and sound != &"":
		var _v := audio.play_at(sound, at)
	if fx != null and effect != &"":
		fx.spawn(effect, Transform3D(Basis.IDENTITY, at))


## A utility grenade's effect: a cloud or a fire, or a blind for the followed player (through gs-fx, so the flash settings cap it).
func on_grenade_fx(info: Dictionary, own_id: int) -> void:
	var _shown := AwGrenadeFx.show(fx, get_tree(), info, own_id)


## A flag changed hands: a different cue for what I did (took, dropped), what happened to my team's flag, and the rest.
func on_flag_event(what: StringName, flag_team: int, by_me: bool, my_team: int) -> void:
	if audio == null:
		return
	var mine := flag_team == my_team
	var id := &""
	match what:
		&"taken":
			id = &"flag_taken_by_me" if by_me else (&"flag_lost" if mine else &"flag_taken")
		&"dropped":
			id = &"flag_lost_back" if by_me else &"flag_dropped"
		&"returned":
			id = &"flag_returned"
		&"captured":
			id = &"flag_captured"
	if id != &"":
		_say_objective(id)


## A control point changed hands (what: captured or swept), [param ours] when this player's side took it.
func on_point_event(what: StringName, ours: bool) -> void:
	if audio == null or (what != &"captured" and what != &"swept"):
		return
	_say_objective(&"point_captured" if ours else &"point_lost")


# hot-script: event handler, runs only when a flag or control point changes hands
## Plays a flag or point call at once; the spoken ones keep the announcer quiet meanwhile.
func _say_objective(id: StringName) -> void:
	var _v := audio.play(id)
	if id != &"flag_dropped" and id != &"flag_returned":
		announcer.hold(Time.get_ticks_msec() * 0.001)


## The grunt scales with the damage (a graze is quieter and higher than a heavy hit) and is left to
## the death cry when the damage was lethal, so the two do not stack into one muddy noise.
func on_hurt(amount: float, lethal: bool = false) -> void:
	var _grunt := GSHurtSound.play(audio, &"hurt", amount, lethal)
	fx.flash(&"hurt_flash")
	fx.spawn(&"hurt_shake", Transform3D.IDENTITY)


const DEATH_BURST_AHEAD := 1.5


func on_died(where: Transform3D) -> void:
	audio.play(&"died")
	announcer.on_own_death()
	# Read at the moment of the death, so the setting needs no apply step. Only the blood is
	# gated: bullet holes are not gore.
	if settings.get_bool(&"gore", true):
		# The origin is the dying player's own feet under their own camera: the drops would hang in the lens as red balls.
		var ahead := Vector3(fx.viewer_forward.x, 0.0, fx.viewer_forward.z)
		if ahead.length_squared() > 0.0001:
			where.origin += ahead.normalized() * DEATH_BURST_AHEAD
		fx.spawn(&"death_burst", where)
	fx.spawn(&"death_shake", Transform3D.IDENTITY)


func on_spawned() -> void:
	audio.play(&"spawned")
	# Everything from the previous life goes. A decal ring that survives a death is one
	# that survives a map change, which is a hole in a wall that no longer exists.
	fx.shake.reset()


## A beacon's ripple went out from [param at]. `FcPlayer.beacon_pulsed`, on every
## client, for every beaconed player — the beaconed one included, who hears their own.
func on_beacon(at: Vector3) -> int:
	if audio == null:
		return 0

	return audio.play_at(BEACON_SOUND, at)


func on_pickup(at: Vector3) -> void:
	audio.play_at(&"pickup", at)


## The local player started or ended a wall run (`GSFpsController.wall_run_changed`,
## never emitted during a replay). Only the start makes a noise; returns the voice, 0 for
## none.
func on_wall_run(running: bool) -> int:
	if audio == null or not running:
		return 0
	return audio.play(WALL_RUN_SOUND)


## The local player jumped off a wall (`GSFpsController.wall_jumped`).
func on_wall_jumped() -> int:
	if audio == null:
		return 0
	return audio.play(WALL_JUMP_SOUND)


## A map changed. Everything drawn for the old one is meaningless now.
func on_map_changed(map_id: StringName = &"") -> void:
	fx.clear()
	blood.clear()
	if parachutes != null:
		parachutes.clear()
	if ambient != null and ambient.has_moods():
		ambient.on_map(map_id)
	elif ambience != null:
		ambience.set_map_bed(bed_for(map_id))


## The new map's water boxes, for the footsteps to wade and splash in. Guarded: an older gs-audio has no `water`.
func on_map_water(volumes: Array[AABB]) -> void:
	if steps != null and &"water" in steps:
		steps.set(&"water", volumes.duplicate())


## Moods by map name prefix (see [method bed_for]); the built-in `dm_` halls hum with machinery, and
## anything else is a daytime breeze unless its sounds vote otherwise.
const AMBIENT_PREFIXES := {
	"surf_": &"open_air", "kz_": &"cave_tunnel", "climb_": &"cave_tunnel", "xc_": &"cave_tunnel",
	"bhop_": &"open_air", "bunnyhop": &"open_air", "dm_": &"industrial",
}


## A map's bed, from its name: the built-in arenas are halls of machinery, a surf map is ramps
## in the air (wind), a climb map is rock (a cave), a hop map is outdoors. By prefix, because
## imported maps arrive by the hundred and nobody will list them.
static func bed_for(map_id: StringName) -> StringName:
	var id := String(map_id).to_lower()
	if id.begins_with("surf_"):
		return &"amb_wind"
	if id.begins_with("kz_") or id.begins_with("climb_") or id.begins_with("xc_"):
		return &"amb_cave"
	if id.begins_with("bhop_") or id.begins_with("bunnyhop"):
		return &"amb_outdoor"
	return &"amb_industrial"


## Everybody on the map steps, once a frame: players and bots, each grounded by a ray (a
## mirrored player's controller is never ticked here, so its own answer is stale).
# hot-script: runs on a join, a leave or a change of weapon or armour, never per frame
func keep_walkers(bodies: Array) -> void:
	if steps == null:
		return
	steps.keep(bodies)
	_hear_local_gear()
	for body: Variant in bodies:
		if body is FcPlayer:
			_follow_gear(body as FcPlayer)


## The gear class [param player] is heard carrying; a game with its own kit overrides this.
# hot-script: runs on a join, a leave or a change of weapon or armour, never per frame
func gear_of(player: FcPlayer) -> StringName:
	return FcStepGear.of_player(player)


## Keeps [param player]'s gear class right from their own change signals, connected once, and sets it now.
# hot-script: runs on a join, a leave or a change of weapon or armour, never per frame
func _follow_gear(player: FcPlayer) -> void:
	if not player.mirror_weapon_changed.is_connected(_wear):
		var _c := player.mirror_weapon_changed.connect(_wear.bind(player))  # perf-lint: allow dynamic_call bound once per player when first followed
	# By name: an older gs-weapon has no held_changed.
	var arsenal := player.arsenal
	if arsenal != null and arsenal.has_signal(&"held_changed") and not arsenal.is_connected(&"held_changed", _wear): # perf-lint: allow dynamic_call once per player, and an older gs-weapon has no such signal
		var _c := arsenal.connect(&"held_changed", _wear.bind(player)) # perf-lint: allow dynamic_call once per player, and an older gs-weapon has no such signal
	if player.health != null and not player.health.armour_changed.is_connected(_wear_armour):
		var _c := player.health.armour_changed.connect(_wear_armour.bind(player))  # perf-lint: allow dynamic_call bound once per player when first followed
	_wear(player)


# hot-script: runs on a join, a leave or a change of weapon or armour, never per frame
func _wear(player: FcPlayer) -> void:
	if steps != null and is_instance_valid(player):
		steps.set_gear(player, gear_of(player))


# hot-script: runs on a join, a leave or a change of weapon or armour, never per frame
func _wear_armour(_armour: float, player: FcPlayer) -> void:
	_wear(player)


## The player at this screen is heard by their own gear ids, at any distance.
# hot-script: runs on a join, a leave or a change of weapon or armour, never per frame
func _hear_local_gear() -> void:
	if steps != null:
		steps.local_body = _camera_player as Node3D if is_instance_valid(_camera_player) else null


## [code]cl_walkers_on_change 0[/code]: the footsteps compare every body against their list on every frame.
static var walkers_on_change: bool = FcFrameProbe.launch_value("cl_walkers_on_change") != "0"

## The game, footsteps node and roster generation the last [method keep_walkers] was for.
var _walkers_game := 0
var _walkers_steps := 0
var _walkers_generation := -1


## Whether [method keep_walkers] is due: a join or leave ([param generation]), another game or a new footsteps node.
func walkers_due(game_id: int, generation: int) -> bool:
	if steps == null:
		return false
	var steps_id := steps.get_instance_id()
	if walkers_on_change and _walkers_generation == generation and _walkers_game == game_id and _walkers_steps == steps_id:
		return false
	_walkers_generation = generation
	_walkers_game = game_id
	_walkers_steps = steps_id
	return true


## Which stock shot (gs-audio `GSAudioShotStock`) each weapon plays; a weapon not listed keeps its single `fire_*` sound.
const SHOT_CLASS := {&"rifle": &"rifle", &"shotgun": &"shotgun", &"rail": &"sniper"}


## The layered shot player and the enclosure probe it reads (gs-audio); `use_shot_rules` hands both the server's cvars.
var shots: GSShotPlayer = null
var shot_enclosure: GSAudioEnclosure = null


func use_shot_rules(rules: GSShotRules) -> void:
	if shots != null:
		shots.rules = rules
	if shot_enclosure != null:
		shot_enclosure.rules = rules


## The report of somebody else's gun (`AwShotFx.shot_sound`) through this presentation's one layered player. Without it each shooter's `AwShotFx` made its own audio manager, enclosure and shot player on its first shot:
## 40 ms a shooter, thirty-one times a match at 16 v 16. A gun's own report when fc-weapons ships one, else its class's stock; false for a class with neither (the single sound plays).
func remote_shot(id: StringName, kind: StringName, at: Vector3, _indoors: bool) -> bool:
	FcLoadTimeline.first_use("remote_shot")
	var t_shot := Time.get_ticks_usec()
	var done := _remote_shot(id, kind, at)
	FcFrameProbe.add(&"fx_remote_shot", t_shot)
	return done


func _remote_shot(id: StringName, kind: StringName, at: Vector3) -> bool:
	if shots == null or audio == null:
		return false
	var weapon_class := AwWeaponSound.class_for(id, kind)
	var shot_id := AwShotLayers.gun_shot_id(id) if kind == GSWeaponOutcome.KIND_SHOT else &""
	if not shots.has_shot(shot_id):
		var stock_class := AwShotLayers.shot_class(weapon_class)
		if stock_class == &"":
			return false
		shot_id = GSAudioShotStock.id_of(stock_class)
	var res := shots.fire(shot_id, at, weapon_class == AwWeaponSound.SUPPRESSED)
	return res.ok and int(res.value_or(0)) > 0


## Hands a world model's shot effects (made on its hand's first shot) this presentation's player for the report.
func share_shots(hand: Node) -> void:
	if hand == null or hand.child_entered_tree.is_connected(_share_shots_with):
		return
	hand.child_entered_tree.connect(_share_shots_with)


func _share_shots_with(child: Node) -> void:
	if child is AwShotFx:
		(child as AwShotFx).shot_sound = remote_shot
		(child as AwShotFx).layered_shots = false


## The roof probe the weapon's shot sounds read (`AwShotFx.roof`): roofed means a room tail follows a shot.
var shot_roof := GSAmbienceRoof.new()


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	out.append("Fatal Contact's presentation layer")
	out.append_array(settings.describe_lines())
	out.append_array(audio.describe_lines())
	if ambient != null:
		out.append("ambience: %s" % str(ambient.describe()))
	out.append_array(fx.describe_lines())
	out.append_array(console.describe_lines())

	if chat_window != null:
		out.append("chat box: %s" % str(chat_window.describe()))

	return out

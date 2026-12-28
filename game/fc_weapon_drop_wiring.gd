extends RefCounted

const FcGrenadeCook := preload("fc_grenade_cook.gd")
const FcContent := preload("fc_content.gd")
## How Fatal Contact feeds the shared dropped-weapon layer: building it, the drop key, and the drop on death.

const WORLD_MODEL_SCRIPT := "res://addons/fc_weapons/view/aw_world_model.gd"
const FcFlagCarry := preload("fc_flag_carry.gd")
const KillPovRules := preload("fc_kill_pov.gd")

## The [E] panel over a dropped weapon: the addon draws 1.6 (three lines of text as tall as the rifle); this is the size of the HUD's own prompt.
const PANEL_TEXT_SCALE := 1.0
const FitCache := preload("fc_drop_fit_cache.gd")
const FcGlassTrace := preload("fc_glass_trace.gd")

## Cvar [code]fc_drop_idle_skip[/code]: 1 lets a player with no drop or use key down this tick or last go straight to
## the auto pickup (their key holds are idle, see [method input]); 0 steps both keys anyway (the reference and the A/B arm).
static var idle_keys_skip := true
## `fc_drop_input_fast`: 1 lets the game answer an idle player's keys from its own typed fields (FcGameInput._drop_input_idle); 0 always runs [method input].
static var input_fast := true

## Seconds a use press that found nothing to take is tried again every tick (cvar [code]fc_use_retry_sec[/code]). The server judges a rising edge on
## one tick: a drop still in its pickup delay, still rolling on the server, or a look that landed a tick late took nothing, and the key's next ticks
## are not edges, so the player tapped again and again.
static var use_retry_sec := 0.8

## Weapons this layer has had a built look of (see [method look]); emptied by [method build].
static var _looked: Dictionary = {}

## Cvar [code]fc_use_tap_full[/code]: 1 lets a tap on the gun already carried take that gun when none of its rounds fit
## (gs-weapon's tap there moves rounds only, so it did nothing); 0 leaves it to the hold. See [method is_full_same_gun].
static var tap_replaces_full := true

## The drop layer's generator seed (see [method build]).
const DROP_SEED := 0x5eed_d7

## The weapon layer, on both sides: the server simulates it, a client draws what it is told.
static func build(game) -> void:
	_looked.clear()
	var layer := GSWeaponDrops.new()
	layer.name = "WeaponDrops"
	layer.rules = game.weapon_drop_rules
	layer.is_authority = game.is_authority
	# `game.headless` is the collision backend and is true on every client; a screen decides drawing.
	layer.draws = not GSPlatform.is_headless()
	layer.collision_mask = game.ragdoll_rules.collision_mask
	layer.keep_slots = [AwWeaponIds.SLOT_MELEE]
	layer.team_of = func(pid: int) -> int: return game.team_of(pid) if not game.teams().is_empty() else 0
	layer.look_of = look
	# What a weapon swapped out by the use key carries on with (gs-weapon API 94; `set` so an older addon ignores it).
	layer.set(&"velocity_of", func(pid: int) -> Vector3:
		var taker = game.player_for(pid)
		return taker.controller.state.velocity if taker != null and taker.controller != null else Vector3.ZERO)
	# gs-weapon randomizes the layer's generator (a drop's spin, the eviction pick); seeded, the same match drops the same
	# way every run, as every other roll on the server is (fc-headless-1: off vs off-again differed at the first drop).
	layer.seed_rng(DROP_SEED)
	game.weapon_drops = layer
	# What is picked up off the floor goes straight into the hand, whichever slot was out. Connected to the layer so
	# every way of taking (tap, hold, swap, ammo, auto pickup) does it. The ids are kept here: `removed` names only the drop.
	var lying: Dictionary[int, StringName] = {}
	layer.dropped.connect(func(drop_id: int, state: Dictionary, _at: Transform3D, _velocity: Vector3, _owner: int) -> void:
		lying[drop_id] = StringName(state["id"]))
	layer.removed.connect(func(drop_id: int, taker_id: int) -> void:
		if taker_id != 0 and game.is_authority:
			_to_hand(game, taker_id, lying.get(drop_id, &""))
		var _gone := lying.erase(drop_id))
	# Ammo taken off a drop that stays, or a hold trading it for the same gun carried: [method input] names the taker.
	layer.ammo_changed.connect(func(_drop_id: int, state: Dictionary) -> void:
		_to_hand(game, int(layer.get_meta(USER, 0)), StringName(state["id"])))
	# A taker is somebody; 0 is expiry and the cap. Gun game reads it to refuse a level for a picked-up weapon.
	layer.removed.connect(func(_drop_id: int, taker_id: int) -> void:
		if taker_id != 0 and game.is_authority:
			game.gungame_picked[taker_id] = true
			game.weapon_takes[taker_id] = game.weapon_takes.get(taker_id, 0) + 1)
	game.add_child(layer)
	if layer.is_authority:
		var spawns: Node = preload("fc_weapon_spawns.gd").new()
		spawns.name = "WeaponSpawns"
		spawns.game = game
		game.weapon_spawns = spawns
		game.add_child(spawns)
		spawns.refresh()
	# A client parks its bodies under the loading cover; a server that draws nothing has no cover, and
	# its first throw of each weapon built and measured the model inside a tick (75 ms for a rifle).
	# The server parks them here, before its first tick.
	if not layer.draws and layer.is_authority:
		warm_server(layer)


## Layer meta: the player whose use key is acting on it, 0 outside [method input].
const USER := &"fc_drop_user"


## Puts [param weapon_id], just picked up by player [param id], in their hand at once.
static func _to_hand(game, id: int, weapon_id: StringName) -> void:
	var player = game.player_for(id) if id != 0 else null
	if player == null or player.arsenal == null or not player.arsenal.carries(weapon_id):
		return
	var def: GSWeaponDef = player.arsenal.catalogue.get_def(weapon_id)
	if def != null:
		player.arsenal.bring_to_hand(def.slot)


## Bodies parked for each weapon a player starts with: a death drops one, and a round's deaths come close together, so one spare left the next drop building a model inside the tick (40 to 70 ms in the bench).
const POOL_DEPTH := 8


## Bodies parked for a weapon no one starts with: one picked up and dropped again by a second carrier while the first
## still lies built the next inside the tick (Drop108, a battle rifle, 70 ms with 9 shader compiles in the owner's
## profile). 1 with cl_drop_pool 0.
const PICK_DEPTH := 3


static func pick_depth() -> int:
	return PICK_DEPTH if preload("fc_hitch_cvars.gd").drop_pool else 1


## Weapons worth parking a drop body for: every one with art, the same set the first-person warm-up walks.
static func prewarm_ids() -> Array:
	return AwWeaponArtTable.table().keys()


## Parks one body per weapon of [param ids] from index [param from] until [param until_msec]; returns the next index. Under the loading cover, a slice a frame, so the first throw builds nothing.
static func prewarm_step(game, ids: Array, from: int, until_msec: int) -> int:
	var next := from
	while next < ids.size() and Time.get_ticks_msec() < until_msec and game.weapon_drops != null:
		game.weapon_drops.prewarm(ids[next], POOL_DEPTH if ids[next] in FcContent.default_loadout() else pick_depth())
		next += 1
	if next >= ids.size() and game.weapon_drops != null:
		game.weapon_drops.set_meta(POOLED, true)
	return next


## Set on a layer whose bodies [method prewarm_step] has parked. A map change builds a new layer, without it.
const POOLED := &"fc_drops_pooled"
## Game meta: the ids whose drop key let go of a flag, until that key is up again.
const SWALLOWED := &"drop_swallowed"


## Whether [param game]'s drop layer still has to be given its parked bodies (true after every game or map rebuild).
static func needs_pool(game) -> bool:
	return game != null and game.weapon_drops != null and game.weapon_drops.draws and not game.weapon_drops.has_meta(POOLED)


const CHARGE_FX := preload("res://addons/fc_weapons/view/aw_charge_fx.gd")

## The meshes and materials of the world model of each weapon of [param ids] from index [param from] until
## [param until_msec], appended to [param into]; returns the next index. A drop body waits outside the tree and
## a held weapon is built when its carrier spawns, so neither is drawn under the loading cover unless handed to it.
static func warm_looks(ids: Array, from: int, until_msec: int, into: Array) -> int:
	var next := from
	if from == 0:
		# The charge ball a watcher sees is built on the first charge (r_held_hooks 346 ms in the owner's profile).
		var ball: Node = CHARGE_FX.new()
		GSRenderWarmup.collect(ball, into)
		ball.free()
	while next < ids.size() and Time.get_ticks_msec() < until_msec:
		var model := look(ids[next], true)
		if model != null:
			# The watcher's reload splits the magazine out of the gun on its first frame; the cut is cached by model.
			model.on_reloading(true)
			GSRenderWarmup.collect(model, into)
			model.free()
		next += 1
	return next


## Parks a body per weapon on a layer that draws nothing, in [method build] before the first tick: a death can drop any weapon, and a first throw
## loads and measures its model (150 to 1150 ms). A weapon whose box [FitCache] remembers is parked without loading its model, so only a host's
## first boot measures them (9.5 s on PH).
static func warm_server(layer: GSWeaponDrops) -> void:
	var started := Time.get_ticks_msec()
	var measured := 0
	for id in prewarm_ids():
		var sig := FitCache.signature(id)
		var fit := FitCache.recall(id, sig)
		if not fit.is_empty():
			layer._fits[id] = fit
		layer.prewarm(id, 1)
		if fit.is_empty():
			measured += 1
			var got: Array = layer._fits.get(id, [])
			# The no-model box means the model did not load (a box mid-import): remembering it would rest this weapon in the floor on every later boot.
			if got.size() == 2 and not (got[0] == GSWeaponDrops.DEFAULT_SIZE and got[1] == Vector3.ZERO):
				FitCache.keep(id, sig, got)
	FitCache.save()
	if measured > 0:
		# Only the boxes were wanted. A boot that remembers them loads no model, so a first boot keeps none either.
		AwModelCache.clear()
	layer.set_meta(SERVER_WARM, true)
	GSLog.info("fc.drops", "server drop warm", {"weapons": prewarm_ids().size(), "measured": measured, "msec": Time.get_ticks_msec() - started})


## Set on a server drop layer once [method warm_server] has parked a body for every weapon.
const SERVER_WARM := &"fc_drops_server_warm"


## Whether the server drop layer of [param game] is still warming (false once done, or when it has none).
static func server_warming(game) -> bool:
	return game != null and game.weapon_drops != null and not game.weapon_drops.draws and not game.weapon_drops.has_meta(SERVER_WARM)


static func teardown(game) -> void:
	if game.weapon_drops != null:
		# Tell the clients every lying weapon is gone (the layer's `removed` becomes WEAPON_GONE). A re-tier rebuilds the world under
		# connected clients with no map change to make them rebuild theirs, so a mirrored drop the server no longer has stayed on
		# the floor: its [E] prompt showed and the press took nothing until the map changed.
		game.weapon_drops.clear()
		game.remove_child(game.weapon_drops)
		game.weapon_drops.queue_free()
		game.weapon_drops = null
	game.drop_held.clear()
	game.use_held.clear()
	game.use_retry.clear()
	game.weapon_takes.clear()
	if game.has_meta(SWALLOWED):
		game.remove_meta(SWALLOWED)


## A key table holds only the ids whose key is down.
static func _hold(table: Dictionary[int, bool], id: int, down: bool, was: bool) -> void:
	if down:
		table[id] = true
	elif was:
		var _up := table.erase(id)


## Keeps the use key's state; the tick it comes up ends a charge half set or half taken off.
# hot-script: rules when the use key goes down or up
static func _use_edge(game, id: int, now: bool, was: bool) -> void:
	_hold(game.use_held, id, now, was)
	if was and not now and game.map_io != null:
		game.map_io.release_for(id)


## The drop key's rising edge throws the weapon in hand along the aim; the use key's takes the
## dropped weapon looked at; with `sv_weapon_drop_auto` an empty slot also takes one in reach.
static func input(game, id: int, player, pair: Array) -> void:
	if not game.is_authority or pair.size() < 2 or pair[1] == null:
		return
	# The shot hooks are put on once a tick by the game's tick ([method hook_shots]), not here once per player.
	var held: bool = (pair[1] as GSWeaponCommand).is_pressed(GSWeaponCommand.BUTTON_DROP)
	var was: bool = game.drop_held.get(id, false)
	_hold(game.drop_held, id, held, was)
	var use_now: bool = (pair[1] as GSWeaponCommand).is_pressed(GSWeaponCommand.BUTTON_USE)
	var used: bool = game.use_held.get(id, false)
	_use_edge(game, id, use_now, used)
	# A flag carrier's drop key lets go of the flag, not the gun. An id is only swallowed while its key is held (set on a
	# held tick, cleared on the first tick up; teardown clears it with `drop_held`), so a key up last tick and this one has
	# nothing to clear: the per-player per-tick meta lookup and its throwaway default dictionary are skipped then.
	if not held:
		if was and game.has_meta(SWALLOWED):
			(game.get_meta(SWALLOWED) as Dictionary).erase(id)
	elif not was and FcFlagCarry.try_drop(game, id, player):
		# The press let go of the flag: the weapon key waits for a release, or it would read the next tick as a new press.
		_swallowed(game)[id] = true
		return
	# One key, one target: a map button or door looked at in reach wins; else the weapon on the floor.
	if use_now and not used and game.map_io != null and game.map_io.press_for(player, id):
		return
	if game.weapon_drops == null or not game.weapon_drops_allowed():
		return
	# Cooking: no pickup (it would swap the live grenade for a harmless one), and a drop key pressed now is spent, so
	# holding it through the throw drops nothing after.
	if (held or use_now or used) and FcGrenadeCook.pin_tick(player) >= 0:
		if held:
			_swallowed(game)[id] = true
		use_now = false
		used = false
	# `auto_pickup` is a server rule, not a class one (not in GSWeaponDropRules.CLASS_KEYS), so it is read off the rules as they are: `resolve(def)` builds a fresh rules object per call, and this ran for every idle player every tick while any drop lay on the floor.
	var auto_pickup: bool = game.weapon_drops.rules.auto_pickup
	# Nobody touched a key this tick or last, and nothing here acts without one (the auto pickup needs a drop and its rule on): the use key's hold has nothing to cancel and the prompt query is skipped. This was ~60 us per player per tick at 64 players.
	if not held and not was and not use_now and not used and not game.use_retry.has(id):
		if not auto_pickup or game.weapon_drops.count() == 0:
			return
		# Only the auto pickup can act. Both keys' holds are idle: every tick that skips a key's step (an early return
		# below) has a key down, so the next tick has `was` or `used` and runs both steps with the key up, which cancels
		# them. Stepping them now would only cancel again, at two rules resolves and a prompt query per player per tick.
		if idle_keys_skip:
			var _picked: int = game.weapon_drops.take_for(player.arsenal, player.controller.state.position + Vector3.UP * 0.5, id,
				class_def_of(game, id))
			return
	var def := class_def_of(game, id)
	var velocity: Vector3 = player.controller.state.velocity
	var _thrown: int = _drop_key(game, id).step(game.weapon_drops, player.arsenal, player.muzzle_position(),
		player.aim_direction(), id, held and not (game.has_meta(SWALLOWED) and (game.get_meta(SWALLOWED) as Dictionary).has(id)),
		game.get_physics_process_delta_time(), def, velocity)
	if held and not was:
		return
	var aim: Vector3 = (pair[1] as GSWeaponCommand).aim_direction()
	var takes_before: int = game.weapon_takes.get(id, 0)
	game.weapon_drops.set_meta(USER, id)
	var edge: bool = use_now and not used
	if edge and use_retry_sec > 0.0:
		game.use_retry[id] = use_retry_sec
	# A release ending a short press over a hold prompt is the key's tap: read what it is over before the key acts.
	var tap_info := {}
	if tap_replaces_full and used and not use_now and _use_key(game, id).hold.is_holding() and game.weapon_drops.count() > 0:
		tap_info = game.weapon_drops.prompt_for(player.arsenal, player.muzzle_position(), aim, def, _team_or_none(game, id))
	var busy: bool = _use_hold(game, id, player, def, use_now, aim)
	if is_full_same_gun(tap_info) and game.weapon_takes.get(id, 0) == takes_before:
		# The tap moved no rounds (none fit): it takes the gun itself, as a hold would, instead of doing nothing.
		var _replaced: int = game.weapon_drops.use(player.arsenal, player.muzzle_position(), aim, id, def, true)
	if game.use_retry.has(id):
		_retry_press(game, id, player, def, aim, takes_before, edge)
	if not busy and auto_pickup and game.weapon_drops.count() > 0:
		var _taken: int = game.weapon_drops.take_for(player.arsenal, player.controller.state.position + Vector3.UP * 0.5, id, def)
	game.weapon_drops.set_meta(USER, 0)


## A use press stays pending for [member use_retry_sec]: from the tick after the press, while nothing was taken, the same
## tap is tried again against the drop looked at. A prompt that needs a hold (the weapon in hand, a swap with `swap_hold`)
## is the key's own business and ends the retry, so a retry never turns a tap into a replace.
static func _retry_press(game, id: int, player, def: GSPlayerClassDef, aim: Vector3, takes_before: int, edge_tick: bool) -> void:
	if game.weapon_takes.get(id, 0) != takes_before:
		game.use_retry.erase(id)
		return
	if edge_tick:
		return
	var left: float = game.use_retry[id] - game.get_physics_process_delta_time()
	if left <= 0.0 or game.weapon_drops == null or player.arsenal == null:
		game.use_retry.erase(id)
		return
	game.use_retry[id] = left
	if game.weapon_drops.count() == 0:
		return
	var team: int = game.team_of(id) if not game.teams().is_empty() else 0
	var info: Dictionary = game.weapon_drops.prompt_for(player.arsenal, player.muzzle_position(), aim, def, team)
	if info.is_empty() or not bool(info.get("can_take", true)):
		return
	if info.get("mode", "") == "ammo" or bool(info.get("hold", false)):
		game.use_retry.erase(id)
		return
	var _taken: int = game.weapon_drops.use(player.arsenal, player.muzzle_position(), aim, id, def, false)
	if game.weapon_takes.get(id, 0) != takes_before:
		game.use_retry.erase(id)


## Client, every frame: the panel over the dropped weapon looked at, and the circle while the use key is held.
static func update_panel(client, pressed: bool, delta: float) -> void:
	var game = client.game
	var player = client.player
	var view: GSWeaponPickupView = client.get_meta(&"pickup_view") if client.has_meta(&"pickup_view") else null
	var hold: GSWeaponUseHold = client.get_meta(&"pickup_hold") if client.has_meta(&"pickup_hold") else null
	if view == null:
		view = GSWeaponPickupView.new()
		view.text_scale = PANEL_TEXT_SCALE
		view.name = "PickupView"
		view.visible = false
		game.add_child(view)
		hold = GSWeaponUseHold.new()
		client.set_meta(&"pickup_view", view)
		client.set_meta(&"pickup_hold", hold)
	var info := {}
	# A replay (killcam) draws a past moment: the live "E to pickup" tag must not hang over its ground weapons.
	var replaying: bool = client.is_inside_tree() and KillPovRules.is_replay_camera(client.get_viewport().get_camera_3d())
	if not replaying and game.weapon_drops != null and player != null and player.is_alive() and player.arsenal != null and game.weapon_drops.count() > 0:
		info = as_tapped(game.weapon_drops.prompt_for(player.arsenal, player.camera.global_position, -player.camera.global_basis.z, game.weapon_drop_class_of(player.player_id), _team_or_none(game, player.player_id)))
	hold.hold_time = game.weapon_drops.rules.hold_time if game.weapon_drops != null else 0.6
	var _event := hold.step(pressed, delta, not info.is_empty() and (info.get("mode", "") == "ammo" or bool(info.get("hold", false))))
	var fill := hold.progress
	if client.hud != null:
		view.key_text = String(client.hud.keys.get(&"use", "E"))
	# Bound once, not a new closure each frame; it reads the client's player at call time, so a respawn needs no rebind.
	if not view.name_of.is_valid():
		view.name_of = func(id: StringName) -> String:
			var p = client.player
			var def: Variant = p.arsenal.catalogue.get_def(id) if p != null and p.arsenal != null else null
			return def.name_or_id() if def != null else String(id)
	# One ring: the crosshair's. The panel's own world circle stays off (fill 0), or two rings fill at once.
	view.show_prompt(info, 0.0)
	if client.hud != null and client.hud.crosshair != null:
		client.hud.crosshair.hold_progress = fill


## Lets every traced shot and splash push a dropped weapon (a splash not through a wall); idempotent, as the trace is built
## later than the layer. The server's tick calls it once a tick, before any player's input.
static func hook_shots(game) -> void:
	if game.weapon_drops == null or game.combat == null or not game.combat.trace is GSTrace:
		return
	var trace: GSTrace = game.combat.trace
	if trace.ray_observer.is_valid():
		return
	var drops: GSWeaponDrops = game.weapon_drops
	drops.can_see = trace.line_of_sight
	trace.ray_observer = func(from: Vector3, dir: Vector3, dist: float) -> void:
		if drops.count() == 0:
			return
		var found := drops.raycast(from, from + dir * dist)
		if not found.is_empty():
			var _pushed := drops.hit(int(found["id"]), found["point"], dir, 3.0)
	if trace is FcGlassTrace:
		(trace as FcGlassTrace).drops = drops
		(trace as FcGlassTrace).drops_observer = trace.ray_observer
	trace.sphere_observer = func(centre: Vector3, radius: float) -> void:
		if drops.count() > 0:
			var _n := drops.blast(centre, radius, 8.0)


## The player's drop key: a press throws at once, or after `sv_weapon_drop_key_hold` seconds held.
static func _drop_key(game, id: int) -> GSWeaponDropKey:
	var keys: Dictionary = game.get_meta(&"drop_keys", {})
	game.set_meta(&"drop_keys", keys)
	var key: GSWeaponDropKey = keys.get(id)
	if key == null:
		key = GSWeaponDropKey.new()
		keys[id] = key
	return key


## Forgets a hold in progress: call on death, respawn and disconnect.
static func reset_drop_key(game, id: int) -> void:
	var keys: Dictionary = game.get_meta(&"drop_keys", {})
	if keys.has(id):
		(keys[id] as GSWeaponDropKey).reset()
	if game.has_meta(SWALLOWED):
		(game.get_meta(SWALLOWED) as Dictionary).erase(id)


## The ids whose drop key let go of a flag and waits for a release.
static func _swallowed(game) -> Dictionary:
	if not game.has_meta(SWALLOWED):
		game.set_meta(SWALLOWED, {})
	return game.get_meta(SWALLOWED)


## The use key on a dropped weapon: the shared rules in [GSWeaponUseKey].
## [param aim] is this tick's look from the command: this runs before the player's own tick takes the command, so the player's aim is the last tick's, and a tap whose edge landed on a turn missed the weapon it was aimed at (no second edge comes).
static func _use_hold(game, id: int, player, def: GSPlayerClassDef, pressed: bool, aim: Vector3) -> bool:
	return _use_key(game, id).step(game.weapon_drops, player.arsenal, player.muzzle_position(), aim, id, pressed,
		game.get_physics_process_delta_time(), def, _team_or_none(game, id))


static func _use_key(game, id: int) -> GSWeaponUseKey:
	var keys: Dictionary = game.get_meta(&"use_keys", {})
	game.set_meta(&"use_keys", keys)
	var key: GSWeaponUseKey = keys.get(id)
	if key == null:
		key = GSWeaponUseKey.new()
		keys[id] = key
	return key


static func _team_or_none(game, id: int) -> int:
	return game.team_of(id) if not game.teams().is_empty() else 0


## Whether [param info] (a [method GSWeaponDrops.prompt_for] answer) is the gun already carried with no room for any of its
## rounds. gs-weapon's tap there only moves rounds, so it did nothing and only a 0.6 s hold took the gun: in a mode where
## everybody carries the same gun (FFA, dm_box) every body's drop was this case, and pickup read as broken there.
static func is_full_same_gun(info: Dictionary) -> bool:
	return tap_replaces_full and not info.is_empty() and bool(info.get("can_take", true)) \
		and info.get("mode", "") == "ammo" and not bool(info.get("ammo_ok", true))


## The prompt as this game's use key acts on it: [method is_full_same_gun] is a plain replace on a tap, no hold.
static func as_tapped(info: Dictionary) -> Dictionary:
	if not is_full_same_gun(info):
		return info
	var out := info.duplicate()
	out["mode"] = "swap"
	out["hold"] = false
	return out


static func class_def_of(game, id: int) -> GSPlayerClassDef:
	if game.player_stack == null or game.player_stack.classes == null:
		return null
	return game.player_stack.classes.def_of(str(id))


## [param now]: build the model in this call whatever [member AwWorldModel.equip_budget_usec] says. A layer's first
## look of a weapon always does: the drop box is measured from it once, and a model left for a later frame measured
## as nothing, so the weapon got the no-model box, drawn at full size and floating off it.
static func look(weapon_id: StringName, now: bool = false) -> Node3D:
	var art: Variant = AwWeaponArtTable.table().get(weapon_id)
	if not (art is AwWeaponVisual):
		return null
	var script: Script = load(WORLD_MODEL_SCRIPT)
	var model: Node3D = script.new()
	# Its wall probe would slide the mesh out of the collision box beside any wall or step.
	model.wall_response = false
	# A lying weapon is a few centimetres of metal: its shadow is not worth a draw in every cascade (128 of them lay in the 32-bot bench).
	model.cast_shadow = false
	var budget: int = script.get(&"equip_budget_usec")
	if now or not _looked.has(weapon_id):
		script.set(&"equip_budget_usec", 0)
		_looked[weapon_id] = true
	var _drawn: GSResult = model.equip(art as AwWeaponVisual)
	script.set(&"equip_budget_usec", budget)
	return model


## Called by the player as it dies, before its arsenal is disabled (a dead arsenal gives up nothing).
static func drop_for_death(game, player) -> void:
	reset_drop_key(game, player.player_id)
	if FcGrenadeCook.drop_live(game, player):
		return
	if game.weapon_drops == null or not game.is_authority or not game.weapon_drops_allowed():
		return
	var state: Variant = player.controller.state
	var _gun: Variant = game.weapon_drops.drop_dead(player.arsenal, state.position + Vector3.UP, state.velocity * 0.5 + Vector3.UP * 2.0, player.player_id, class_def_of(game, player.player_id))


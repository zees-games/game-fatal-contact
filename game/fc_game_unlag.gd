@tool
extends "fc_game_vars.gd"

const FcSideLoops := preload("fc_side_loops.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const FcShownRows := preload("fc_shown_rows.gd")

## [method unlag_rows] in gs-sim, made with the first rewound shot.
var _shown_rows: FcShownRows = null

## gs-sim's table of the players when its rows are this tick's roster, else null: the script walks the players itself.
func state_table() -> Object:
	return _native_tick.state if _native_tick_on and _native_tick.state_holds(_roster_gen) else null


## After everybody moved: a player who came down onto another's head kills them, and bounces. GameSpice Sim finds who did;
## the rules a stomp follows stay here. Server-authoritative; a client's prediction of the bounce is corrected by the next snapshot.
# native-twin: GSSimFalls.land
func _resolve_stomps() -> void:
	if not config.stomp_enabled or combat == null or _falls == null:
		return
	_tell_stomp_rules()
	_falls.land(state_table(), _players, config.stomp_min_speed, not teams().is_empty(), _tick, _stomp)


## One landing GSSimFalls heard: [param id] came down on [param victim] at [param fall] m/s.
# hot-script: rules what a stomp does, run only when somebody lands on a head
func _stomp(id: int, victim: int, fall: float) -> void:
	var player: FcPlayer = _players.get(id)
	# An earlier stomp of this tick may have killed them.
	if player == null or not player.health.alive:
		return
	_sync_stomp_config()
	var state: GSFpsState = player.controller.state
	var hit := GSDamage.make(id, victim, stomp.amount(), combat.damage_type(FcContent.DAMAGE_STOMP))
	hit.tick = _tick
	hit.point = state.position
	hit.weapon_id = FcContent.DAMAGE_STOMP
	hit.context["why"] = &"stomp"
	hit.context["ignores_teams"] = stomp.rules.same_team
	var _applied := combat.apply_damage(hit)
	if hit.refused:
		return
	if stomp.rules.bounce > 0.0:
		state.velocity.y = stomp.rules.bounce
	stomped.emit(id, victim, fall, state.position, stomp.rules.sound, stomp.rules.effect)
	if progress != null:
		progress.record(id, FcStats.STOMPS)


## Hands GameSpice Sim the cfg's landing rules, again only when one of them or the tick rate changed.
# native-twin: GSSimFalls.set_stomps
func _tell_stomp_rules() -> void:
	var wait := int(config.stomp_cooldown_sec * float(tick_rate))
	if config.stomp_head_tolerance == _told_tolerance and wait == _told_wait and config.stomp_same_team == _told_same_team:
		return
	_told_tolerance = config.stomp_head_tolerance
	_told_wait = wait
	_told_same_team = config.stomp_same_team
	_falls.set_stomps(_told_tolerance, _told_wait, _told_same_team, FcPlayerTunables.radius_m(), FcPlayerTunables.stand_height_m(), FcPlayerTunables.crouch_height_m())


## Notes in Rust how fast each living player falls as the tick begins.
# native-twin: GSSimFalls.note_all
func _note_falls() -> void:
	if not is_authority or not config.stomp_enabled:
		return
	if not _falls_asked:
		_falls_asked = true
		_falls = FcSideLoops.make_native(&"GSSimFalls", &"land")
	if _falls != null:
		_falls.note_all(state_table(), _players)


## Copies the cfg's stomp numbers onto [member stomp]'s rules. Rules the cfg does not own (sound ids) too.
func _sync_stomp_config() -> void:
	var r := stomp.rules
	r.enabled = config.stomp_enabled
	r.damage = config.stomp_damage
	r.min_speed = config.stomp_min_speed
	r.head_tolerance = config.stomp_head_tolerance
	r.same_team = config.stomp_same_team
	r.bounce = config.stomp_bounce
	r.cooldown_sec = config.stomp_cooldown_sec
	# Interned only when the cfg string changes: a StringName from a String hashes it every tick.
	if not _stomp_names_synced or config.stomp_sound != _stomp_sound_of or config.stomp_effect != _stomp_effect_of:
		_stomp_names_synced = true
		_stomp_sound_of = config.stomp_sound
		_stomp_effect_of = config.stomp_effect
		r.sound = StringName(_stomp_sound_of)  # perf-lint: allow alloc only when the cfg's sound changes
		r.effect = StringName(_stomp_effect_of)  # perf-lint: allow alloc only when the cfg's effect changes


## gs-sim's [code]GSSimFalls[/code]: this tick's falls and who may stomp again when. Null without the library: nobody stomps.
var _falls: Object = null
var _falls_asked := false
## The rules it was last told.
var _told_tolerance := -1.0
var _told_wait := -1
var _told_same_team := false


## The cfg strings [member stomp]'s sound and effect were last interned from.
var _stomp_sound_of := ""


var _stomp_effect_of := ""


var _stomp_names_synced := false


## Where player [param id] was at [param at] (a fractional tick), between the two
## recorded ticks either side; null when the history does not reach that far.
# native-twin: GSSimUnlagRing.position_at
func unlag_position_at(id: int, at: float) -> Variant:
	var ring := _unlag_ring()
	return ring.position_at(id, at) if ring != null else null


## Player [param id]'s crouch fraction at [param at], lerped as [method unlag_position_at] is; -1 when not recorded.
# native-twin: GSSimUnlagRing.crouch_at
func unlag_crouch_at(id: int, at: float) -> float:
	var ring := _unlag_ring()
	return float(ring.crouch_at(id, at)) if ring != null else -1.0


## gs-combat's rewind: every other living player, put where they were at [param view_tick], in the stance they had then: the zones fit the present
## crouch, and a target that crouched since would be traced a standing head too short. [b]Alive as of [param view_tick], not as of now[/b]: a hitscan
## shot whose view tick is no later than a player's death ([member _died_tick]) traces them too.
func _unlag_rewind(view_tick: float) -> void:
	for id in _players:
		if id == _unlag_shooter:
			continue
		var player: FcPlayer = _players[id]
		var traded := false
		if not player.health.alive:
			traded = _unlag_shot and float(_died_tick.get(id, -1)) >= view_tick
			if not traded:
				if shot_debug and _unlag_ray != null:
					# The tick they died at: a death after the view is traced (above), so this names one before it.
					_unlag_skipped[id] = "dead since %d" % int(_died_tick.get(id, -1))
				continue
		# A hitscan shot: where the shooter's screen blended them, when the command named its two snapshots.
		var then: Variant = shot_feet_fn.call(id, _unlag_shooter, view_tick) if _unlag_shot and shot_feet_fn.is_valid() else null  # perf-lint: allow dynamic_call a hook Callable held once, not a lookup by name
		var crouch := -1.0
		if then != null and shot_crouch_fn.is_valid():
			crouch = shot_crouch_fn.call(id, _unlag_shooter, view_tick)  # perf-lint: allow dynamic_call as above
		var why := ""
		if then == null:
			# shot_debug: why the bridge gave this target the ring rather than a pair the shooter drew.
			if shot_debug and _unlag_shot and shot_feet_fn.is_valid():
				why = str(shot_feet_fn.get_object().get(&"shot_ring_why"))  # perf-lint: allow all once per rewound shot, not per tick; shot_*_fn hooks are Callables held on the game
			then = ring_feet(id, view_tick)
		if then == null:
			if shot_debug and _unlag_ray != null:
				_unlag_skipped[id] = "unrecorded"
			continue
		if shot_debug and _unlag_ray != null:
			_note_nearest(id, then, player.global_position, why)
		_unlag_moved[id] = player.global_position
		player.global_position = then
		if traded:
			# Only for this trace: [method _unlag_restore] takes the zones back, and gs-health refuses the damage.
			player.hitboxes.enabled = true
			_unlag_traded[id] = true
		if crouch < 0.0:
			crouch = unlag_crouch_at(id, view_tick)
		if crouch >= 0.0 and player.controller != null and crouch != player.controller.state.crouch_fraction:
			player.fit_hitboxes_to_crouch(crouch)
			_unlag_refit[id] = true
		if shot_debug and _unlag_ray != null and _unlag_nearest.has("id") and int(_unlag_nearest["id"]) == id:
			# The stance and zones the trace met: a miss at a torso gap the HITs share is told apart from here.
			_unlag_nearest["crouch"] = snappedf(crouch, 0.01)
			_unlag_nearest["k"] = snappedf(player._fit_k, 0.001)
			_unlag_nearest["zones"] = player.hitboxes.enabled


## [method _unlag_rewind] as rows `[id, feet xyz, crouch or -1]` for GSSimWorld, which moves its own zones: the same
## targets, feet and stance, and no player is touched. [param fired_tick] is the tick the shooter's command was measured from.
func unlag_rows(shooter: int, view_tick: float, fired_tick: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var was := _unlag_fired_tick
	_unlag_shooter = shooter
	_unlag_shot = true
	if _shown_rows == null:
		_shown_rows = FcShownRows.new()  # perf-lint: allow alloc once a game
	var native: Variant = _shown_rows.rows(self, _unlag_ring(), shooter, view_tick)
	if native != null:
		return native
	_unlag_fired_tick = fired_tick
	for id in _players:
		if id == shooter or (not _players[id].health.alive and float(_died_tick.get(id, -1)) < view_tick):
			continue
		var then: Variant = shot_feet_fn.call(id, shooter, view_tick) if shot_feet_fn.is_valid() else null  # perf-lint: allow dynamic_call a hook Callable held once, not a lookup by name
		var crouch := -1.0
		if then != null and shot_crouch_fn.is_valid():
			crouch = shot_crouch_fn.call(id, shooter, view_tick)  # perf-lint: allow dynamic_call as above
		if then == null:
			then = ring_feet(id, view_tick)
		if then == null:
			continue
		var feet: Vector3 = then
		if crouch < 0.0:
			crouch = unlag_crouch_at(id, view_tick)
		out.append_array(PackedFloat64Array([id, feet.x, feet.y, feet.z, crouch]))  # perf-lint: allow alloc once per target of a rewound shot
	_unlag_fired_tick = was
	return out


## [member shot_debug]: keeps the rewound target whose torso (feet + 0.98 m) the traced ray passes nearest.
func _note_nearest(id: int, feet: Vector3, now: Vector3, why: String = "") -> void:
	var torso := feet + Vector3(0.0, 0.98 * preload("fc_player_tunables.gd").body_scale(), 0.0)
	var along := (torso - _unlag_ray.origin).dot(_unlag_ray.direction)
	if along <= 0.0:
		return
	var gap := (_unlag_ray.origin + _unlag_ray.direction * along).distance_to(torso)
	if not _unlag_nearest.is_empty() and float(_unlag_nearest.gap) <= gap:
		return
	_unlag_nearest = {"id": id, "gap": snappedf(gap, 0.001), "dist": snappedf(along, 0.01), "how": String(_last_rewind_key),  # perf-lint: allow all once per rewound shot, not per tick; shot_*_fn hooks are Callables held on the game
		"feet": feet.snappedf(0.001), "now": now.snappedf(0.001)}
	if why != "":
		_unlag_nearest["why"] = why


## Player id -> how a named target stood past the shooter's samples (target_ahead or target_held): its pair, the view tick and the room's newest snapshot, for [member shot_debug]'s line.
var _unlag_ahead: Dictionary = {}  # perf-lint: allow all hitreg bookkeeping keyed by peer id, mixed value shapes, per-server not per-tick-per-entity


## [member shot_debug]: how a named target stood past the shooter's samples: its own pair, the view tick, the room's newest
## snapshot the same command named (newer than the target's = the target was left out of snapshots; no newer = the client's
## view ran past everything it had received) and the command's base tick. Called by FcNetBridge's shot source with its FcPlayerNet.
func note_shot_ahead(other_id: int, shooter, pair: Vector2i, view_tick: float, kind: StringName) -> void: # perf-lint: allow untyped_param an FcPlayerNet, which this server half does not preload; only under shot_debug
	var base: int = shooter.last_view_base if shooter.last_view_base >= 0 else shooter.last_view_tick
	var room_newer: int = base - shooter.last_view_back + shooter.last_view_span if shooter.last_view_back >= 0 else -1
	_unlag_ahead[other_id] = "%s pair %d..%d view %.2f room_newer %d base %d" % [kind, pair.x, pair.y, view_tick, room_newer, base]  # perf-lint: allow all only under shot_debug, once per shot


## And back, after the trace.
func _unlag_restore() -> void:
	for id in _unlag_moved:
		var player: FcPlayer = _players.get(id)
		if player != null:
			player.global_position = _unlag_moved[id]
	_unlag_moved.clear()
	for id in _unlag_refit:
		var player: FcPlayer = _players.get(id)
		if player != null:
			player.fit_hitboxes_to_stance()
	_unlag_refit.clear()
	for id in _unlag_traded:
		var player: FcPlayer = _players.get(id)
		if player != null:
			player.hitboxes.enabled = player.health.alive


## gs-health's refusal of damage to the dead ([method GSHealth.apply]).
const DEAD_REFUSAL := "victim is already dead"

## A hit on a player the rewind traced alive though they died since: gs-health refused it ("already dead",
## no damage, no second kill), and the shooter is still told it landed, with nothing dealt and not lethal.
## Their client drew the hit on a body it was right to draw alive.
func _confirm_traded_hits(shot: GSShot) -> void:
	for damage in shot.damages:
		# Refused for being dead and nothing else: friendly fire or spawn protection on the same body is not a hit.
		if damage.refusal == DEAD_REFUSAL and _unlag_traded.has(damage.victim) and damage.attacker != damage.victim:
			hit_confirmed.emit(damage.attacker, damage.victim, 0.0, damage.point, damage.is_headshot(), false)  # perf-lint: allow all once per rewound shot, not per tick; shot_*_fn hooks are Callables held on the game
	_unlag_traded.clear()


## Slots in a position ring: [constant UNLAG_SECONDS] of ticks at this game's rate (never under [constant UNLAG_HISTORY]).
func unlag_history() -> int:
	return maxi(UNLAG_HISTORY, ceili(UNLAG_SECONDS * float(tick_rate)) + 2)


## Everybody's recent feet and crouch (GSSimUnlagRing); null without the library, and then no shot is rewound.
func _unlag_ring() -> Object:
	if not _unlag_asked:
		_unlag_asked = true
		_unlag_native = FcSideLoops.make_native(&"GSSimUnlagRing", &"record_all")
	return _unlag_native


## Where a rewound body may reach outside its feet point: the middle of a standing body, and its half height with arms.
const SWEPT_MIDDLE := Vector3(0.0, 0.9, 0.0)
const SWEPT_PAD := 1.4


## Where everyone stands this tick, and the wind this tick's bullets fly in.
# native-twin: GSSimMatchAir.step
func _unlag_and_air() -> void:
	_unlag_record()
	if air != null and air.clock != null:
		air.clock.step(float(_tick), bullet_bridge.bullets if bullet_bridge != null else null)  # perf-lint: allow dynamic_call one a tick


## `[centres, radii]` over the ring, or `[]` when it cannot say, which keeps the bullet in script.
# native-twin: GSSimUnlagRing.swept
func _unlag_swept(oldest_tick: float) -> Array:  # perf-lint: allow untyped_array the shape gs-weapon asks for
	var ring := _unlag_ring()
	if ring == null or not ring.has_method(&"swept"):  # perf-lint: allow dynamic_call one a tick for all lagged bullets
		return []  # perf-lint: allow alloc only on natives without swept()
	return ring.call(&"swept", oldest_tick, SWEPT_MIDDLE, SWEPT_PAD)  # perf-lint: allow dynamic_call one a tick for all lagged bullets


## Records every player's position for this tick, for [method _unlag_rewind].
# native-twin: GSSimUnlagRing.record_all
func _unlag_record() -> void:
	var ring := _unlag_ring()
	if ring == null:
		return
	ring.set_history(unlag_history())
	ring.record_all(_tick, state_table(), _players, TELEPORT_CUT)


func player_ids() -> Array[int]:
	# Asked for by a dozen steps of every tick, and the roster changes a few times a match: sorted once per change.
	# Callers only read it, and a change replaces the array rather than editing it, so a loop over it is safe.
	if _ids_cache.size() == _players.size():
		return _ids_cache
	var out: Array[int] = []
	for key in _players.keys():
		out.append(int(key))
	out.sort()
	_ids_cache = out
	return out


## Which side a player is on, or 0 in a free-for-all.
func team_of(id: int) -> int:
	if not is_authority and replicated_teams.has(id):
		return int(replicated_teams[id])

	if match_node == null or match_node.teams == null:
		return 0

	return match_node.teams.team_of(str(id))


## The sides in play, empty in a free-for-all.
func teams() -> Array[GSTeam]:
	# A client's own match is the mode it started in (free-for-all), not the one the server plays:
	# the sides come from the mode it is shown, which is what the server announced.
	if not is_authority:
		var shown := _mode_shown()
		if shown != null and shown.is_team_mode():
			if _shown_sides_for != shown:
				_shown_sides_for = shown
				_shown_sides = shown.teams()
			return _shown_sides

	if match_node != null and match_node.teams != null:
		return match_node.teams.teams

	# A free-for-all asks this several times a tick: one shared empty list, never a fresh one (callers only read it).
	return _no_sides


func player_for(id: int) -> FcPlayer:
	return _players.get(id)


## The mode on show (the top layer answers; null here).
func _mode_shown() -> FcMode:
	return null


var _shown_sides: Array[GSTeam] = []


var _shown_sides_for: FcMode = null


var _no_sides: Array[GSTeam] = []


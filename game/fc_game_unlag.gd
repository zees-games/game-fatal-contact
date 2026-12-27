@tool
extends "fc_game_vars.gd"

const FcSideLoops := preload("fc_side_loops.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const FcPlayerZones := preload("fc_player_zones.gd")
const FcShownRows := preload("fc_shown_rows.gd")

## [method unlag_rows] in gs-sim, made with the first rewound shot.
var _shown_rows: FcShownRows = null

## gs-sim's table of the players when its rows are this tick's roster, else null: the script walks the players itself.
func state_table() -> Object:
	return _native_tick.state if _native_tick_on and _native_tick.state_holds(_roster_gen) else null


## After everybody moved: a player who came down onto another's head kills them, and bounces.
## Server-authoritative; a client's prediction of the bounce is corrected by the next snapshot.
func _resolve_stomps() -> void:
	if not config.stomp_enabled or combat == null:
		return
	# The hulls are gathered only once someone falls fast enough to stomp: GSStomp.find
	# returns 0 below min_speed without reading them, and most ticks nobody does.
	# The fall speeds are read first, in the order the walk noted them (the roster's), so no player is fetched for the rest.
	var gathered := false
	var least: float = config.stomp_min_speed
	var ids := PackedInt64Array()
	var falls := PackedFloat64Array()
	if _falls_on:
		ids = _falls.fallers(least)
		if ids.is_empty():
			return
		falls = _falls.speeds(least)
	else:
		for id: int in _pre_vy:
			var down: float = -_pre_vy[id]
			if down >= least:
				ids.append(id)
				falls.append(down)
	# The rules are read from here on only, so the cfg is copied for a tick with a faller.
	_sync_stomp_config()
	var body := FcSolidBody.head_query(stomp.rules.head_tolerance)
	for k in ids.size():
		var id := ids[k]
		var fall := falls[k]
		var player: FcPlayer = _players.get(id)
		if player == null or not player.health.alive:
			continue
		var state: GSFpsState = player.controller.state
		if _falls_on and _falls_under:
			# Heads that may be under these feet, off the resident rows: the script builds no hull for the rest.
			var beneath: PackedInt64Array = _falls.under(state_table(), id, state.position, body)
			if beneath.is_empty():
				continue
			_clear_stomp_hulls()
			for other: int in beneath:
				_add_stomp_hull(other)
			gathered = false
		else:
			gathered = _near_stomp_hulls(state.position, gathered)
		var radius: float = player.controller.tunables.radius
		# Only the hulls under these feet: GSStomp.find refuses the rest on these same two tests, so its answer is unchanged.
		var hulls := _stomp_hulls_under(id, state.position, radius)
		if hulls.is_empty():
			continue
		var victim := stomp.find(
			id, state.position, radius, fall,
			team_of(id) if not teams().is_empty() else -1, hulls, _tick, tick_rate
		)
		if victim == 0:
			continue
		var hit := GSDamage.make(id, victim, stomp.amount(), combat.damage_type(FcContent.DAMAGE_STOMP))
		hit.tick = _tick
		hit.point = state.position
		hit.weapon_id = FcContent.DAMAGE_STOMP
		hit.context = {"why": &"stomp", "ignores_teams": stomp.rules.same_team}
		var _applied := combat.apply_damage(hit)
		if hit.refused:
			continue
		if stomp.rules.bounce > 0.0:
			state.velocity.y = stomp.rules.bounce
		stomped.emit(id, victim, fall, state.position, stomp.rules.sound, stomp.rules.effect)
		if progress != null:
			progress.record(id, FcStats.STOMPS)


## The hulls [GSStomp] may find under feet at [param at]: those in reach of them, else everybody's, which [param gathered] says are already there.
## Returns whether everybody's are gathered now.
# native-twin: GSSimFalls.under
func _near_stomp_hulls(at: Vector3, gathered: bool) -> bool:
	var near: Variant = _stomp_zone.near_box(AABB(at - _STOMP_REACH, _STOMP_REACH * 2.0), state_table(), FcSideLoops.stomps)
	if near == null:
		if not gathered:
			_gather_stomp_hulls()
		return true
	# In player_ids' order, which breaks a tie between two heads.
	var close: PackedInt64Array = near
	close.sort()
	_clear_stomp_hulls()
	for other: int in close:
		_add_stomp_hull(other)
	return false


## Notes in Rust how fast each living player falls as the tick begins, off their own rows; false leaves
## [member _pre_vy] to the walk. A speed is the tick's first one, where the walk reads each at that player's turn.
# native-twin: GSSimFalls.note
func _note_falls() -> bool:
	if not FcSideLoops.stomps or not config.stomp_enabled or not FcSideLoops.rows_marked():
		return false
	var table := state_table()
	if table == null:
		return false
	if not _falls_asked:
		_falls_asked = true
		_falls = FcSideLoops.create(true, &"GSSimFalls")
		_falls_under = _falls != null and _falls.has_method(&"under")  # perf-lint: allow dynamic_call once, as the library is found
	if _falls == null:
		return false
	var owed: PackedInt64Array = _falls.note(table)
	for id in owed:
		var player: FcPlayer = _players.get(id)
		if player != null and player.controller != null:
			_falls.tell(id, player.controller.state.velocity.y)
	return true


func _clear_stomp_hulls() -> void:
	_st_ids.clear()
	_st_feet.clear()
	_st_team.clear()
	_st_height.clear()
	_st_radius.clear()


func _gather_stomp_hulls() -> void:
	_clear_stomp_hulls()
	for id in player_ids():
		_add_stomp_hull(id)


func _add_stomp_hull(id: int) -> void:
	var other: FcPlayer = _players.get(id)
	if other == null or not other.health.alive or other.controller == null:
		return
	_st_ids.append(id)
	_st_feet.append(other.controller.state.position)
	_st_team.append(team_of(id) if not teams().is_empty() else -1)
	_st_height.append(FcSolidBody.height_of(other.controller))
	_st_radius.append(other.controller.tunables.radius)


## The hulls GSStomp.find would weigh for feet at [param feet]: its head-gap and reach tests, same arithmetic, same order.
func _stomp_hulls_under(attacker: int, feet: Vector3, radius: float) -> Array:
	var hulls: Array = []
	var tolerance: float = stomp.rules.head_tolerance
	for i in _st_ids.size():
		if _st_ids[i] == attacker:
			continue
		var other := _st_feet[i]
		if absf(feet.y - (other.y + _st_height[i])) > tolerance:
			continue
		if Vector2(feet.x - other.x, feet.z - other.z).length() > radius + _st_radius[i]:
			continue
		hulls.append({"id": _st_ids[i], "feet": other, "team": _st_team[i], "height": _st_height[i], "radius": _st_radius[i]})
	return hulls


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


## Around a faller's feet, metres each way: past any head gap, height and pair of radii a cfg allows.
const _STOMP_REACH := Vector3(8.0, 8.0, 8.0)

## gs-sim's [code]GSSimFalls[/code], or null; asked for once.
var _falls: Object = null
var _falls_asked := false
## Whether the library names the heads under a faller's feet (gs-sim 67).
var _falls_under := false
var _stomp_zone := FcPlayerZones.new()


## The cfg strings [member stomp]'s sound and effect were last interned from.
var _stomp_sound_of := ""


var _stomp_effect_of := ""


var _stomp_names_synced := false


## What [member _unlag] answers for a player with no ring yet: shared and read-only, so a miss allocates nothing.
const _NO_RING: Array = []


## Every live player's hull this tick, in roster order, as plain columns: a falling player's
## [method _stomp_hulls_under] reads these instead of a dictionary per player per faller.
var _st_ids := PackedInt64Array()


var _st_feet := PackedVector3Array()


var _st_team := PackedInt64Array()


var _st_height := PackedFloat64Array()


var _st_radius := PackedFloat64Array()
## [method _unlag_record_native]'s columns, kept between ticks.
var _ur_ids := PackedInt64Array()
var _ur_feet := PackedVector3Array()
var _ur_crouch := PackedFloat32Array()
## The ring last asked whether it can read the players' rows, and its answer.
var _ur_native: RefCounted = null
var _ur_rows := false


## Where player [param id] was at [param at] (a fractional tick), between the two
## recorded ticks either side; null when the history does not reach that far.
func unlag_position_at(id: int, at: float) -> Variant:
	var native := _unlag_ring()
	if native != null:
		return native.position_at(id, at)
	var ring: Array = _unlag.get(id, _NO_RING)  # perf-lint: allow untyped_array a ring holds three packed arrays of different types
	# Below tick 0, -1 % 128 indexes the last slot, whose unfilled tag is -1 too.
	if ring.is_empty() or at < 0.0:
		return null
	var positions: PackedVector3Array = ring[0]
	var ticks: PackedInt32Array = ring[1]
	var lo := floori(at)
	var size := positions.size()
	var a := lo % size
	var b := (lo + 1) % size
	if ticks[a] != lo:
		return null
	if ticks[b] != lo + 1:
		return positions[a]
	return positions[a].lerp(positions[b], at - float(lo))


## Player [param id]'s crouch fraction at [param at], lerped as [method unlag_position_at] is; -1 when not recorded.
func unlag_crouch_at(id: int, at: float) -> float:
	var native := _unlag_ring()
	if native != null:
		return float(native.crouch_at(id, at))
	var ring: Array = _unlag.get(id, _NO_RING)  # perf-lint: allow untyped_array a ring holds three packed arrays of different types
	if ring.size() < 3 or at < 0.0:
		return -1.0
	var crouches: PackedFloat32Array = ring[2]
	var ticks: PackedInt32Array = ring[1]
	var lo := floori(at)
	var a := lo % ticks.size()
	var b := (lo + 1) % ticks.size()
	if ticks[a] != lo:
		return -1.0
	if ticks[b] != lo + 1:
		return crouches[a]
	return lerpf(crouches[a], crouches[b], at - float(lo))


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


## The native rings (GSSimUnlagRing) while `sv_native_unlag` is on and GameSpice Sim has them; null runs the script rings.
func _unlag_ring() -> Object:
	if native_unlag == 0:
		return null
	if _unlag_native == null and not _unlag_native_missing:
		if ClassDB.class_exists(&"GSSimUnlagRing"):
			_unlag_native = ClassDB.instantiate(&"GSSimUnlagRing")
		else:
			_unlag_native_missing = true
			if ClassDB.class_exists(preload("fc_native_phases.gd").LIBRARY_PROBE):
				GSLog.error("fc.unlag", "sv_native_unlag is on but GameSpice Sim has no GSSimUnlagRing; the rewind history stays in script")
			else:
				GSLog.warn("fc.unlag", "gs-sim library not loaded; the rewind history stays in script")
	return _unlag_native


## Where a rewound body may reach outside its feet point: the middle of a standing body, and its half height with arms.
const SWEPT_MIDDLE := Vector3(0.0, 0.9, 0.0)
const SWEPT_PAD := 1.4


## Where everyone stands this tick, and the wind this tick's bullets fly in.
# hot-script: two calls a tick; the ring is recorded and the bullets flown in gs-sim
func _unlag_and_air() -> void:
	_unlag_record()
	if air != null:
		air.step(float(_tick), bullet_bridge.bullets if bullet_bridge != null else null)  # perf-lint: allow dynamic_call one a tick


## Lets lagged bullets fly natively: gs-weapon 99 asks for the boxes the bodies swept since a tick. Older ones stay in script.
# hot-script: once per bullet bridge
func _hook_swept_bounds(bullets: GSWeaponBullets) -> void:
	if &"rewound_bounds_fn" in bullets:
		bullets.set(&"rewound_bounds_fn", _unlag_swept)  # perf-lint: allow dynamic_call once per match, older gs-weapon lacks it


## `[centres, radii]` over the ring, or `[]` when it cannot say, which keeps the bullet in script.
# hot-script: one call a tick for all lagged bullets, answered by gs-sim's ring
func _unlag_swept(oldest_tick: float) -> Array:  # perf-lint: allow untyped_array the shape gs-weapon asks for
	var ring := _unlag_ring()
	if ring == null or not ring.has_method(&"swept"):  # perf-lint: allow dynamic_call one a tick for all lagged bullets
		return []  # perf-lint: allow alloc only on natives without swept()
	return ring.call(&"swept", oldest_tick, SWEPT_MIDDLE, SWEPT_PAD)  # perf-lint: allow dynamic_call one a tick for all lagged bullets


## Applies `sv_native_unlag`: both kinds of ring start empty, so neither answers from history the other recorded.
func apply_native_unlag() -> void:
	_unlag.clear()
	if _unlag_native != null:
		_unlag_native.clear()
	if native_unlag == 0:
		_unlag_native = null


## Records every player's position for this tick, for [method _unlag_rewind].
func _unlag_record() -> void:
	var native := _unlag_ring()
	if native != null:
		_unlag_record_native(native)
		return
	for id in _players:
		var player: FcPlayer = _players[id]
		var ring: Array = _unlag.get(id, _NO_RING)  # perf-lint: allow untyped_array a ring holds three packed arrays of different types
		if ring.is_empty():
			var positions := PackedVector3Array()
			positions.resize(unlag_history())
			var ticks := PackedInt32Array()
			ticks.resize(unlag_history())
			ticks.fill(-1)
			ring = [positions, ticks]  # perf-lint: allow alloc once a player, the first tick they are recorded
			_unlag[id] = ring
		if ring.size() < 3:
			var fresh := PackedFloat32Array()
			fresh.resize((ring[1] as PackedInt32Array).size())
			ring.append(fresh)
		# Packed arrays are values: taken out, written, and put back, or the write lands
		# on a copy and the history stays empty (it did, the first time).
		var positions: PackedVector3Array = ring[0]
		var ticks: PackedInt32Array = ring[1]
		var crouches: PackedFloat32Array = ring[2]
		# The ring's own references are dropped while the three are written, so each write is in place: with them
		# held, every write copies the whole 128-slot array (three copies per player per tick).
		ring[0] = null
		ring[1] = null
		ring[2] = null
		var slot := _tick % ticks.size()
		var before := (_tick - 1) % ticks.size()
		# A respawn or a teleport: rewinding across it would stand hitboxes where they died.
		if ticks[before] == _tick - 1 and positions[before].distance_to(player.global_position) > TELEPORT_CUT:
			ticks.fill(-1)
		positions[slot] = player.global_position
		ticks[slot] = _tick
		var ctl := player.controller  # one named get, not two
		crouches[slot] = ctl.state.crouch_fraction if ctl != null else 0.0
		ring[0] = positions
		ring[1] = ticks
		ring[2] = crouches
		_unlag[id] = ring


## [method _unlag_record] in one call: the same feet, crouch fractions and teleport cut, in Rust's rings.
## With the players' own rows in Rust (`sv_native_unlag_rows`) only those whose row is out of date are gathered here.
func _unlag_record_native(native: RefCounted) -> void:
	if native != _ur_native:
		_ur_native = native
		_ur_rows = native.has_method(&"record_state")  # perf-lint: allow dynamic_call once a library object; an older gs-sim lacks it
	var table := state_table() if _ur_rows and FcSideLoops.unlag_rows and FcSideLoops.rows_marked() else null
	if table != null:
		native.set_history(unlag_history())
		var owed: PackedInt64Array = native.record_state(_tick, table, TELEPORT_CUT)
		if not owed.is_empty():
			_unlag_record_owed(native, owed)
		return
	var n := _players.size()
	_ur_ids.resize(n)
	_ur_feet.resize(n)
	_ur_crouch.resize(n)
	var i := 0
	for id in _players:
		var player: FcPlayer = _players[id]
		_ur_ids[i] = id
		_ur_feet[i] = player.global_position
		var ctl := player.controller  # one named get, not two
		_ur_crouch[i] = ctl.state.crouch_fraction if ctl != null else 0.0
		i += 1
	native.set_history(unlag_history())
	var _ok: bool = native.record(_tick, _ur_ids, _ur_feet, _ur_crouch, TELEPORT_CUT)


## The players [code]record_state[/code] could not read, from their nodes.
func _unlag_record_owed(native: RefCounted, owed: PackedInt64Array) -> void:
	_ur_ids.clear()
	_ur_feet.clear()
	_ur_crouch.clear()
	for id in owed:
		var player: FcPlayer = _players.get(id)
		if player == null:
			continue
		_ur_ids.append(id)
		_ur_feet.append(player.global_position)
		var ctl := player.controller
		_ur_crouch.append(ctl.state.crouch_fraction if ctl != null else 0.0)
	var _ok: bool = native.record(_tick, _ur_ids, _ur_feet, _ur_crouch, TELEPORT_CUT)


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


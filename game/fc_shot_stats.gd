extends RefCounted

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNativeShots := preload("fc_native_shots.gd")

## Shots fired against damage applied, per shooter: the debug counter behind "the bots shoot at me and I take nothing". Every shot the combat resolves (or refuses) is filed under its attacker. Read with [method report]; one signal call per shot.
## fired shots handed to the combat; damaged took health or armour; refused turned away before tracing (rate limit, shooter dead); prevented struck a body whose damage was refused (spawn protection, friendly fire)
## miss_aim hit nothing, more than BODY_RADIUS from every other player; miss_blocked stopped on the level short of a player in line; miss_on_line hit nothing yet were on line with a player and nothing between: the bug class

## Metres from a player's body axis that still counts as "on line" for the miss classes (the hull is about 0.4).
const BODY_RADIUS := 0.3

## Chest height above the feet used for the on-line test, metres.
const BODY_HEIGHT := 1.0

const KEEP := 32

const CHEST := Vector3.UP * BODY_HEIGHT

## Reason -> count, for refused shots and prevented damage.
var refusals: Dictionary = {}

## attacker id -> {fired, damaged, refused, prevented, miss_aim, miss_blocked, miss_on_line}
var by_shooter: Dictionary = {}

## The last KEEP shots that were on line and still hit nothing.
var on_line_log: Array[Dictionary] = []

var _game: Object = null

## Reason -> its refusals key, so a refused shot or damage builds no string.
var _shot_keys: Dictionary = {}
var _damage_keys: Dictionary = {}

## Every player's id and chest this game tick, gathered at the tick's first miss: everybody has moved before its shots resolve.
var _chests_tick := -1
var _chest_ids := PackedInt64Array()
var _chests := PackedVector3Array()


## Starts counting what [param game]'s combat resolves. Call after the combat is built.
func attach(game: Object) -> void:
	_game = game
	var combat: Object = game.get("combat")
	if combat == null:
		return
	if not combat.is_connected(&"shot_resolved", _on_resolved):
		combat.connect(&"shot_resolved", _on_resolved)
		combat.connect(&"shot_refused", _on_refused)


func reset() -> void:
	by_shooter.clear()
	refusals.clear()
	on_line_log.clear()


func row(attacker: int) -> Dictionary:
	if not by_shooter.has(attacker):
		by_shooter[attacker] = {
			"fired": 0, "damaged": 0, "refused": 0, "prevented": 0,
			"miss_aim": 0, "miss_blocked": 0, "miss_on_line": 0,
		}
	return by_shooter[attacker]


func _on_refused(shot: GSShot, reason: String) -> void:
	var r := row(shot.attacker)
	r["fired"] += 1
	r["refused"] += 1
	var key: Variant = _shot_keys.get(reason)
	if key == null:
		key = "shot: " + reason
		_shot_keys[reason] = key
	refusals[key] = int(refusals.get(key, 0)) + 1


func _on_resolved(shot: GSShot) -> void:
	var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	_resolved(shot)
	if t_lap != 0: FcFrameProbe.lap(&"st_shotstats", t_lap)


func _resolved(shot: GSShot) -> void:
	var r := row(shot.attacker)
	r["fired"] += 1
	var applied := false
	var prevented := false
	for damage: GSDamage in shot.damages:
		if damage.refused:
			prevented = true
			var key: Variant = _damage_keys.get(damage.refusal)
			if key == null:
				key = "damage: " + str(damage.refusal)
				_damage_keys[damage.refusal] = key
			refusals[key] = int(refusals.get(key, 0)) + 1
		elif damage.health_lost + damage.armour_absorbed > 0.0:
			applied = true
	if applied:
		r["damaged"] += 1
	elif prevented:
		r["prevented"] += 1
	else:
		_classify_miss(shot, r)


## Why a shot that touched nobody touched nobody: aimed off, stopped by the level, or (the bug class) on line.
func _classify_miss(shot: GSShot, r: Dictionary) -> void:
	var dir: Vector3 = shot.direction
	var impact_t := INF
	if not shot.impacts.is_empty():
		impact_t = shot.origin.distance_to(shot.impacts[0])
	var best_lateral := INF
	var best_t := 0.0
	var best_id := 0
	var tracer: FcNativeShots = _game._native_tracer if _game != null and is_instance_valid(_game) else null
	if tracer != null and tracer.measures(shot):
		var near := tracer.nearest_to_line(shot.origin, dir, CHEST, shot.attacker)
		if not near.is_empty():
			best_id = int(near[0])
			best_lateral = near[1]
			best_t = near[2]
	elif _game != null and is_instance_valid(_game):
		_gather_chests()
		var origin: Vector3 = shot.origin
		var attacker: int = shot.attacker
		for i in _chests.size():
			var v := _chests[i] - origin
			var t := v.dot(dir)
			if t <= 0.0:
				continue
			var lateral := (v - dir * t).length()
			if lateral >= best_lateral or _chest_ids[i] == attacker:
				continue
			# Asked last, and at the shot: an earlier shot of this tick may have killed them.
			var p: Node3D = _game.player_for(_chest_ids[i])
			if p == null or not p.is_alive():
				continue
			best_lateral = lateral
			best_t = t
			best_id = _chest_ids[i]
	if best_lateral > BODY_RADIUS:
		r["miss_aim"] += 1
	elif impact_t < best_t - BODY_RADIUS:
		r["miss_blocked"] += 1
	else:
		r["miss_on_line"] += 1
		on_line_log.append({"attacker": shot.attacker, "tick": shot.tick, "victim": best_id,
			"lateral": best_lateral, "distance": best_t, "impact": impact_t})
		if on_line_log.size() > KEEP:
			on_line_log.pop_front()


## [member _chests] for this tick. A flying bullet's hit resolves inside its own rewind: those places are read for it alone.
func _gather_chests() -> void:
	var tick: int = _game.current_tick()
	var rewound: bool = not _game._unlag_moved.is_empty()
	if tick == _chests_tick and not rewound:
		return
	_chests_tick = -1 if rewound else tick
	_chest_ids.clear()
	_chests.clear()
	for id: int in _game.player_ids():
		var p: Node3D = _game.player_for(id)
		if p != null:
			_chest_ids.append(id)
			_chests.append(p.global_position + CHEST)


## Totals over every shooter (or only [param ids] when given).
func total(ids: Array = []) -> Dictionary:
	var out := {"fired": 0, "damaged": 0, "refused": 0, "prevented": 0, "miss_aim": 0, "miss_blocked": 0, "miss_on_line": 0}
	for id in by_shooter:
		if not ids.is_empty() and not ids.has(id):
			continue
		for k in out:
			out[k] += int(by_shooter[id][k])
	return out


## One line per shooter that fired, busiest first, then the refusal reasons and the last on-line misses.
func report(limit: int = 40) -> String:
	var ids: Array = by_shooter.keys()
	ids.sort_custom(func(a: int, b: int) -> bool: return by_shooter[a]["fired"] > by_shooter[b]["fired"])
	var lines: PackedStringArray = []
	var t := total()
	lines.append("shots: fired %d damaged %d (%.0f%%) prevented %d refused %d | misses: aim %d blocked %d on_line %d" % [
		t["fired"], t["damaged"], 100.0 * float(t["damaged"]) / maxf(float(t["fired"]), 1.0),
		t["prevented"], t["refused"], t["miss_aim"], t["miss_blocked"], t["miss_on_line"]])
	for id: int in ids.slice(0, limit):
		var r: Dictionary = by_shooter[id]
		lines.append("  #%d: fired %d damaged %d prevented %d refused %d aim %d blocked %d on_line %d" % [
			id, r["fired"], r["damaged"], r["prevented"], r["refused"], r["miss_aim"], r["miss_blocked"], r["miss_on_line"]])
	for reason: String in refusals:
		lines.append("  reason %s x%d" % [reason, refusals[reason]])
	for entry in on_line_log.slice(maxi(on_line_log.size() - 5, 0)):
		lines.append("  on-line miss: %s" % str(entry))
	return "\n".join(lines)

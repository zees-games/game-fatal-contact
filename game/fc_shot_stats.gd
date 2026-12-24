extends RefCounted

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNativeShots := preload("fc_native_shots.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## Shots fired against damage applied, per shooter: the debug counter behind "the bots shoot at me and I take nothing". Every shot the combat resolves (or refuses) is filed under its attacker. Read with [method report]; one signal call per shot.
## fired shots handed to the combat; damaged took health or armour; refused turned away before tracing (rate limit, shooter dead); prevented struck a body whose damage was refused (spawn protection, friendly fire)
## miss_aim: no pellet's own line went through another player's torso; miss_blocked: one did, but the level stopped it short of them; miss_on_line: one did with nothing between, and still hit nothing: the bug class
## The lines are the pellets', spread included, never the aim before it: a bullet scattered off a body is an aim miss.

## Radius of the ball inside the torso that counts as "on line", metres on the 1.8 m body the zones are drawn for (times the body scale). The torso capsule's own radius, so a line through it must hit.
const BODY_RADIUS := 0.3

## Its height above the feet, metres on that same body: within the full width of the torso standing and crouched.
const BODY_HEIGHT := 0.85

## How far short of the body the level must stop a pellet for the miss to be "blocked", metres. GSSimShotTally's own.
const BLOCK_SLACK := 0.3

## How far off a pellet's line an impact may lie and still be that pellet's, metres.
const IMPACT_SLACK := 0.02

const KEEP := 32

## What GSSimShotTally.count files a shot as.
const DAMAGED := 0
const REFUSED := 1
const PREVENTED := 2

## Reason -> count, for refused shots and prevented damage.
var refusals: Dictionary = {}:
	get: return refusals if _tally == null else _tally.call(&"refusals")

## attacker id -> {fired, damaged, refused, prevented, miss_aim, miss_blocked, miss_on_line}
var by_shooter: Dictionary = {}:
	get: return by_shooter if _tally == null else _tally.call(&"rows")

## The last KEEP shots that were on line and still hit nothing.
var on_line_log: Array[Dictionary] = []:
	get: return on_line_log if _tally == null else _tally.call(&"on_line")

var _game: Object = null

## The GSSimShotTally that holds all of the above, or null for the script's own; chosen by [method reset].
var _tally: Object = null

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
	reset()
	var combat: Object = game.get("combat")
	if combat == null:
		return
	if not combat.is_connected(&"shot_resolved", _on_resolved):
		combat.connect(&"shot_resolved", _on_resolved)
		combat.connect(&"shot_refused", _on_refused)


func reset() -> void:
	_tally = FcSideLoops.create(FcSideLoops.shot_stats, &"GSSimShotTally")
	by_shooter.clear()
	refusals.clear()
	on_line_log.clear()


## The counts of [param attacker]: the live row in script, a copy from the library.
func row(attacker: int) -> Dictionary:
	if _tally != null:
		return _tally.call(&"row", attacker)
	if not by_shooter.has(attacker):
		by_shooter[attacker] = {
			"fired": 0, "damaged": 0, "refused": 0, "prevented": 0,
			"miss_aim": 0, "miss_blocked": 0, "miss_on_line": 0,
		}
	return by_shooter[attacker]


func _on_refused(shot: GSShot, reason: String) -> void:
	if _tally != null:
		_tally.call(&"count", shot.attacker, REFUSED)
		_tally.call(&"refuse", "shot", reason)
		return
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
	if _tally != null:
		_file(shot)
		return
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


## [method _resolved] into the library: what the damages say, or the miss with the numbers it is classed by.
func _file(shot: GSShot) -> void:
	var applied := false
	var prevented := false
	for damage: GSDamage in shot.damages:
		if damage.refused:
			prevented = true
			_tally.call(&"refuse", "damage", str(damage.refusal))
		elif damage.health_lost + damage.armour_absorbed > 0.0:
			applied = true
	if applied:
		_tally.call(&"count", shot.attacker, DAMAGED)
	elif prevented:
		_tally.call(&"count", shot.attacker, PREVENTED)
	else:
		_file_miss(shot)


func _file_miss(shot: GSShot) -> void:
	var judged := _judge(shot)
	if judged.is_empty():
		# Nobody near is what the library files as an aim miss.
		_tally.call(&"missed_near", shot.attacker, shot.tick, INF, judged)
	else:
		_tally.call(&"missed_near", shot.attacker, shot.tick, judged[3], judged.slice(0, 3))


func _tracer() -> FcNativeShots:
	return _game._native_tracer if _game != null and is_instance_valid(_game) else null


## Middle of the torso above the feet, at the size the hit zones are built.
static func chest() -> Vector3:
	return Vector3.UP * (BODY_HEIGHT * FcPlayerTunables.body_scale())


## The largest distance from [method chest] that is on line. Never over BODY_RADIUS, the most the library accepts.
static func on_line_radius() -> float:
	return BODY_RADIUS * minf(FcPlayerTunables.body_scale(), 1.0)


## How far the pellet along [param dir] flew before the level stopped it; INF when nothing did.
static func _impact_along(shot: GSShot, dir: Vector3) -> float:
	var best := INF
	for at: Vector3 in shot.impacts:
		var v := at - shot.origin
		var t := v.dot(dir)
		if t >= 0.0 and t < best and (v - dir * t).length() <= IMPACT_SLACK:
			best = t
	return best


## `[id, lateral, along, impact]` of the pellet that most needs explaining: through a torso and unstopped, else through
## a torso and stopped short; empty when no pellet's line meets one.
func _judge(shot: GSShot) -> PackedFloat64Array:
	if shot.pellets.is_empty():
		return _judge_line(shot, shot.direction)
	var out := PackedFloat64Array()
	for dir: Vector3 in shot.pellets:
		var judged := _judge_line(shot, dir)
		if judged.is_empty():
			continue
		if not _stopped_short(judged):
			return judged
		if out.is_empty():
			out = judged
	return out


func _judge_line(shot: GSShot, dir: Vector3) -> PackedFloat64Array:
	var near := _nearest(shot, dir)
	if near.is_empty() or near[1] > on_line_radius():
		return PackedFloat64Array()
	near.append(_impact_along(shot, dir))
	return near


static func _stopped_short(judged: PackedFloat64Array) -> bool:
	return judged[3] < judged[2] - BLOCK_SLACK


## Why a shot that touched nobody touched nobody: aimed off, stopped by the level, or (the bug class) on line.
func _classify_miss(shot: GSShot, r: Dictionary) -> void:
	var judged := _judge(shot)
	if judged.is_empty():
		r["miss_aim"] += 1
	elif _stopped_short(judged):
		r["miss_blocked"] += 1
	else:
		r["miss_on_line"] += 1
		on_line_log.append({"attacker": shot.attacker, "tick": shot.tick, "victim": int(judged[0]),
			"lateral": judged[1], "distance": judged[2], "impact": judged[3]})
		if on_line_log.size() > KEEP:
			on_line_log.pop_front()


## `[id, lateral, along]` of the living player nearest the line of [param shot] along [param dir]; empty for nobody.
func _nearest(shot: GSShot, dir: Vector3) -> PackedFloat64Array:
	var tracer := _tracer()
	if tracer != null and tracer.measures(shot):
		return tracer.nearest_to_line(shot.origin, dir, chest(), shot.attacker)
	if _game == null or not is_instance_valid(_game):
		return PackedFloat64Array()
	_gather_chests()
	var origin: Vector3 = shot.origin
	var attacker: int = shot.attacker
	var best_lateral := INF
	var best_t := 0.0
	var best_id := 0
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
	if best_lateral == INF:
		return PackedFloat64Array()
	return PackedFloat64Array([best_id, best_lateral, best_t])


## [member _chests] for this tick. A flying bullet's hit resolves inside its own rewind: those places are read for it alone.
func _gather_chests() -> void:
	var tick: int = _game.current_tick()
	var rewound: bool = not _game._unlag_moved.is_empty()
	if tick == _chests_tick and not rewound:
		return
	_chests_tick = -1 if rewound else tick
	_chest_ids.clear()
	_chests.clear()
	var up := chest()
	for id: int in _game.player_ids():
		var p: Node3D = _game.player_for(id)
		if p != null:
			_chest_ids.append(id)
			_chests.append(p.global_position + up)


## Totals over every shooter (or only [param ids] when given).
func total(ids: Array = []) -> Dictionary:
	var rows := by_shooter
	var out := {"fired": 0, "damaged": 0, "refused": 0, "prevented": 0, "miss_aim": 0, "miss_blocked": 0, "miss_on_line": 0}
	for id in rows:
		if not ids.is_empty() and not ids.has(id):
			continue
		for k in out:
			out[k] += int(rows[id][k])
	return out


## One line per shooter that fired, busiest first, then the refusal reasons and the last on-line misses.
func report(limit: int = 40) -> String:
	var rows := by_shooter
	var ids: Array = rows.keys()
	ids.sort_custom(func(a: int, b: int) -> bool: return rows[a]["fired"] > rows[b]["fired"])
	var lines: PackedStringArray = []
	var t := total()
	lines.append("shots: fired %d damaged %d (%.0f%%) prevented %d refused %d | misses: aim %d blocked %d on_line %d" % [
		t["fired"], t["damaged"], 100.0 * float(t["damaged"]) / maxf(float(t["fired"]), 1.0),
		t["prevented"], t["refused"], t["miss_aim"], t["miss_blocked"], t["miss_on_line"]])
	for id: int in ids.slice(0, limit):
		var r: Dictionary = rows[id]
		lines.append("  #%d: fired %d damaged %d prevented %d refused %d aim %d blocked %d on_line %d" % [
			id, r["fired"], r["damaged"], r["prevented"], r["refused"], r["miss_aim"], r["miss_blocked"], r["miss_on_line"]])
	var reasons := refusals
	for reason: String in reasons:
		lines.append("  reason %s x%d" % [reason, reasons[reason]])
	var log := on_line_log
	for entry in log.slice(maxi(log.size() - 5, 0)):
		lines.append("  on-line miss: %s" % str(entry))
	return "\n".join(lines)

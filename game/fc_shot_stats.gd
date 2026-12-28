extends RefCounted

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## Shots against damage per shooter (read with [method report]): fired; damaged (took health or armour); refused (never traced: rate limit, dead shooter); prevented (spawn protection, friendly fire).
## miss_aim: no pellet's own line went through another player's torso; miss_blocked: one did, but the level stopped it short; miss_on_line: one did with nothing between and still hit nothing (the bug class).
## The lines are the pellets', spread included, never the aim before it: a bullet scattered off a body is an aim miss.

## Radius of the ball inside the torso that counts as "on line", metres on the 1.8 m body the zones are drawn for (times the body scale). The torso capsule's own radius, so a line through it must hit.
const BODY_RADIUS := 0.3

## Its height above the feet, metres on that same body: within the full width of the torso standing and crouched.
const BODY_HEIGHT := 0.85

## What GSSimShotTally.count files a shot as.
const DAMAGED := 0
const REFUSED := 1
const PREVENTED := 2

## Reason -> count, for refused shots and prevented damage.
var refusals: Dictionary = {}:
	get: return {} if _tally == null else _tally.call(&"refusals")

## attacker id -> {fired, damaged, refused, prevented, miss_aim, miss_blocked, miss_on_line}
var by_shooter: Dictionary = {}:
	get: return {} if _tally == null else _tally.call(&"rows")

## The library's last shots that were on line and still hit nothing.
var on_line_log: Array[Dictionary] = []:
	get: return on_line_log if _tally == null else _tally.call(&"on_line")  # empty without the library

var _game: Object = null

## The GSSimShotTally that holds all of the above; made by [method reset], null only without the library.
var _tally: Object = null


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
	_tally = FcSideLoops.make_native(&"GSSimShotTally", &"miss")


## A copy of the counts of [param attacker].
func row(attacker: int) -> Dictionary:
	return _tally.call(&"row", attacker) if _tally != null else {}


func _on_refused(shot: GSShot, reason: String) -> void:
	if _tally == null:
		return
	_tally.call(&"count", shot.attacker, REFUSED)
	_tally.call(&"refuse", "shot", reason)


func _on_resolved(shot: GSShot) -> void:
	var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	if _tally != null:
		_file(shot)
	if t_lap != 0: FcFrameProbe.lap(&"st_shotstats", t_lap)


## Files [param shot]: what the damages say, or the miss with the numbers it is classed by.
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


## A miss, judged where everybody stands now: at the shot, inside a flying bullet's own rewind too.
func _file_miss(shot: GSShot) -> void:
	_tally.miss(shot.attacker, shot.tick, shot.origin, shot.direction, shot.pellets, shot.impacts, chest(), on_line_radius(), _game._players)


## Middle of the torso above the feet, at the size the hit zones are built.
static func chest() -> Vector3:
	return Vector3.UP * (BODY_HEIGHT * FcPlayerTunables.body_scale())


## The largest distance from [method chest] that is on line. Never over BODY_RADIUS, the most the library accepts.
static func on_line_radius() -> float:
	return BODY_RADIUS * minf(FcPlayerTunables.body_scale(), 1.0)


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

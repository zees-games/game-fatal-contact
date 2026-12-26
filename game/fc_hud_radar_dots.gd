## The radar's dots as one 2D MultiMesh buffer. gs-sim's [code]GSSimRadar.frame[/code] builds it in one call;
## [method _frame_script] is its specification and builds the same buffer without the library (a plain web export).
extends RefCounted

const Rules := preload("fc_radar_rules.gd")
const FcPlayer := preload("fc_player.gd")

const CLASS := &"GSSimRadar"
const API := 1
## Floats of one instance: transform (8), colour (4), custom data (4: heading, floor, ping, clamped).
const FLOATS := 16
const STEP := 32
const PING := 0.5
const STALE := 0.5
## The fields of the view [method frame] takes, in order.
enum View { NOW, EYE_X, EYE_Y, EYE_Z, YAW, PPM, HALF_W, HALF_H, CIRCLE, VIEWER_ID, VIEWER_TEAM, SIDED,
	TEAM_ON, ENEMY_ON, ALWAYS, SHOT_TIME, SHOT_FADE, FLOOR_BAND, FLOOR_ALPHA, MARGIN,
	TEAM_R, TEAM_G, TEAM_B, ENEMY_R, ENEMY_G, ENEMY_B, FIRE_WRAP, COUNT }

## Off, the script builds the buffer even with the library.
static var native_enabled := true

## Dots in the last [method frame]'s buffer.
var count := 0

var _native: Object = null
var _seen: Dictionary[int, int] = {}
## Each living player's last loud shot: when, and where with the yaw in the fourth number.
var _marked: Dictionary[int, float] = {}
var _marks: Dictionary[int, Vector4] = {}
var _last := 0.0
var _buffer := PackedFloat32Array()


func _init() -> void:
	if ClassDB.class_exists(CLASS) and ClassDB.class_get_integer_constant(CLASS, &"API") == API:
		_native = ClassDB.instantiate(CLASS)


func clear() -> void:
	if _native != null:
		_native.call(&"clear")
	_seen.clear()
	_marked.clear()
	_marks.clear()
	count = 0


## [param silent] names the weapons whose use gives nobody away.
func frame(players: Array[FcPlayer], view: PackedFloat64Array, silent: PackedStringArray) -> PackedFloat32Array:
	if _native != null and native_enabled:
		var out: PackedFloat32Array = _native.call(&"frame", players, view, silent)  # perf-lint: allow dynamic_call the native is reached by ClassDB name
		count = _native.call(&"count")  # perf-lint: allow dynamic_call the native is reached by ClassDB name
		return out
	return _frame_script(players, view, silent)


# native-twin: GSSimRadar.frame
func _frame_script(players: Array[FcPlayer], view: PackedFloat64Array, silent: PackedStringArray) -> PackedFloat32Array:
	var now := view[View.NOW]
	if now - _last > STALE:
		_seen.clear()
	_last = now
	count = 0
	var viewer := int(view[View.VIEWER_ID])
	# The fire count is only a few bits on the wire: any step is a shot, a wrap included.
	var wrap := maxi(int(view[View.FIRE_WRAP]), 1)
	for p in players:
		var state: GSFpsState = p.controller.state if p.controller != null else null
		if state == null:
			continue
		var id := p.player_id
		var fire_count := 0
		if p.mirrored:
			fire_count = p.mirror_fire_seq
		elif p.weapons != null:
			fire_count = p.weapons.fire_seq
		fire_count %= wrap
		var fresh := posmod(fire_count - int(_seen.get(id, fire_count)), wrap)
		_seen[id] = fire_count
		if p.health == null or not p.health.alive:
			_marked.erase(id)
			continue
		var at := state.position
		var yaw := state.yaw
		if fresh > 0 and _loud(p, silent):
			_marked[id] = now
			_marks[id] = Vector4(at.x, at.y, at.z, yaw)
		if id != viewer:
			_dot(view, id, p.team, at, yaw)
	var room := maxi(ceili(float(count) / STEP), 1) * STEP * FLOATS
	if _buffer.size() != room:
		_buffer.resize(room)
	for i in range(count * FLOATS, room):
		_buffer[i] = 0.0
	return _buffer


func _loud(p: FcPlayer, silent: PackedStringArray) -> bool:
	var held := p.mirror_weapon
	if not p.mirrored:
		var def: GSWeaponDef = p.arsenal.current_def() if p.arsenal != null else null
		held = def.id if def != null else &""
	return not silent.has(String(held))


func _dot(view: PackedFloat64Array, id: int, team: int, pos: Vector3, yaw: float) -> void:
	var now := view[View.NOW]
	var viewer_team := int(view[View.VIEWER_TEAM])
	var mate := view[View.SIDED] != 0.0 and viewer_team >= 0 and team == viewer_team
	var shot := _marked.has(id)
	var age := now - _marked[id] if shot else INF
	var strength := 1.0
	var keep_at_edge := true
	if mate:
		if view[View.TEAM_ON] == 0.0:
			return
	elif view[View.ENEMY_ON] == 0.0:
		return
	elif view[View.ALWAYS] == 0.0:
		strength = Rules.shot_strength(age, view[View.SHOT_TIME], view[View.SHOT_FADE])
		if not shot or strength <= 0.0:
			return
		var mark := _marks[id]
		pos = Vector3(mark.x, mark.y, mark.z)
		yaw = mark.w
		keep_at_edge = false
	var eye := Vector3(view[View.EYE_X], view[View.EYE_Y], view[View.EYE_Z])
	var half := Vector2(view[View.HALF_W], view[View.HALF_H])
	var circle := view[View.CIRCLE] != 0.0
	var at := Rules.to_radar(eye, view[View.YAW], pos, view[View.PPM])
	var clamped := 0.0
	if not Rules.inside(at, half, circle, view[View.MARGIN]):
		if not keep_at_edge:
			return
		at = Rules.clamp_to_edge(at, half, circle, view[View.MARGIN])
		clamped = 1.0
	var level := Rules.floor_of(pos.y - eye.y, view[View.FLOOR_BAND])
	if level != 0:
		strength *= view[View.FLOOR_ALPHA]
	var ping := age / PING if age < PING else -1.0
	var rgb := View.TEAM_R if mate else View.ENEMY_R
	var i := count * FLOATS
	if _buffer.size() < i + FLOATS:
		_buffer.resize(i + FLOATS * STEP)
	var row: PackedFloat32Array = [1.0, 0.0, 0.0, at.x, 0.0, 1.0, 0.0, at.y,  # perf-lint: allow alloc script fallback, at most one a dot
		view[rgb], view[rgb + 1], view[rgb + 2], strength,
		view[View.YAW] - deg_to_rad(yaw), float(level), ping, clamped]
	for j in FLOATS:
		_buffer[i + j] = row[j]
	count += 1

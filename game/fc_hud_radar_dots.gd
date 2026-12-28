## The radar's dots as one 2D MultiMesh buffer. gs-sim's [code]GSSimRadar.frame[/code] builds it in one call.
extends RefCounted

const FcPlayer := preload("fc_player.gd")

const CLASS := &"GSSimRadar"
const API := 1
## Floats of one instance: transform (8), colour (4), custom data (4: heading, floor, ping, clamped).
const FLOATS := 16
## The fields of the view [method frame] takes, in order.
enum View { NOW, EYE_X, EYE_Y, EYE_Z, YAW, PPM, HALF_W, HALF_H, CIRCLE, VIEWER_ID, VIEWER_TEAM, SIDED,
	TEAM_ON, ENEMY_ON, ALWAYS, SHOT_TIME, SHOT_FADE, FLOOR_BAND, FLOOR_ALPHA, MARGIN,
	TEAM_R, TEAM_G, TEAM_B, ENEMY_R, ENEMY_G, ENEMY_B, FIRE_WRAP, COUNT }

## Dots in the last [method frame]'s buffer.
var count := 0

var _native: Object = null


func _init() -> void:
	if ClassDB.class_exists(CLASS) and ClassDB.class_get_integer_constant(CLASS, &"API") == API:
		_native = ClassDB.instantiate(CLASS)


func clear() -> void:
	if _native != null:
		_native.call(&"clear")
	count = 0


## [param silent] names the weapons whose use gives nobody away. Empty without the library.
func frame(players: Array[FcPlayer], view: PackedFloat64Array, silent: PackedStringArray) -> PackedFloat32Array:
	if _native == null:
		return PackedFloat32Array()
	var out: PackedFloat32Array = _native.call(&"frame", players, view, silent)  # perf-lint: allow dynamic_call the native is reached by ClassDB name
	count = _native.call(&"count")  # perf-lint: allow dynamic_call the native is reached by ClassDB name
	return out

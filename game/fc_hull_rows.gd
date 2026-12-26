extends RefCounted
## [method FcGame._add_hull_at] over all of [method FcHullNear.between]'s rows in one gs-sim call: the hulls a lag-compensated
## mover stops at. A game with its own `_add_hull_at` or body rules keeps the script loop, as does a library without the class.

const FcGame := preload("fc_game.gd")
const FcNativePhases := preload("fc_native_phases.gd")

const GAME_HOOKS: PackedStringArray = ["_add_hull_at"]
const RULE_HOOKS: PackedStringArray = ["blocks"]

## Cvar `cl_hull_rows`: 0 reads each row in script.
static var enabled := true

var _native: Object = null


func _init(game: Object) -> void:
	if not GSSim.has(&"hull_rows"):
		FcNativePhases.warn_lacks("cl_hull_rows", "GSSimHullRows")
	elif not GSNativeHooks.overridden(game, FcGame, GAME_HOOKS, "hull rows"):
		_native = ClassDB.instantiate(&"GSSimHullRows")


## Whether [param rules] can be answered for here.
func ready(rules: GSPlayerBodyRules) -> bool:
	return enabled and _native != null and not GSNativeHooks.overridden(rules, GSPlayerBodyRules, RULE_HOOKS, "hull rows")


## The hulls player [param id] at [param me_at] stops at, of [param rows].
## native-twin: GSSimHullRows.against
func against(rows: PackedFloat64Array, ids: PackedInt64Array, roster: Array, id: int, me_at: Vector3, coarse: float, reach: float, pair: Callable) -> Array:  # perf-lint: allow untyped_array the hull list the controller takes
	return _native.against(rows, ids, roster, id, me_at, coarse, reach, pair)

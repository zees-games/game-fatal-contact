extends RefCounted

## What the server's small per-tick loops that GameSpice Sim runs have in common.

## Counts the writes of any player's tunables: `fc_effects.gd` scales everybody again when it moved.
static var speed_writes := 0

## GameSpice Objective's native tick, by path: the pinned addon may be older than it.
const _OBJECTIVE_NATIVE := "res://addons/gs_objective/runtime/gs_objective_native.gd"


## Tells gs-objective which tick to run; it keeps the script's for a kind, set or rule with a script of its own.
## [param areas]: the mode counts people in areas, and this gs-objective can be fed. Flags take [method FcObjectiveFeed.step].
static func apply_objectives(areas: bool) -> void:
	if ResourceLoader.exists(_OBJECTIVE_NATIVE):
		load(_OBJECTIVE_NATIVE).set(&"native_enabled", areas)


## A new [param cls] for a loop only gs-sim runs, or null, logged as an error, when the library is missing or lacks [param method].
static func make_native(cls: StringName, method: StringName) -> Object:
	if ClassDB.class_exists(cls) and ClassDB.class_has_method(cls, method):
		return ClassDB.instantiate(cls)
	GSLog.error("fc.native", "GameSpice Sim is missing or too old: no %s.%s" % [cls, method])
	return null

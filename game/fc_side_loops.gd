extends RefCounted

## What the server's small per-tick loops that GameSpice Sim runs have in common.

## Counts the writes of any player's tunables: `fc_effects.gd` scales everybody again when it moved.
static var speed_writes := 0

## A new [param cls] for a loop only gs-sim runs, or null, logged as an error, when the library is missing or lacks [param method].
static func make_native(cls: StringName, method: StringName) -> Object:
	if ClassDB.class_exists(cls) and ClassDB.class_has_method(cls, method):
		return ClassDB.instantiate(cls)
	GSLog.error("fc.native", "GameSpice Sim is missing or too old: no %s.%s" % [cls, method])
	return null

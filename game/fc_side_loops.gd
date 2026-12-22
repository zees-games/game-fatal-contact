extends RefCounted

## The switches of the server's small per-tick loops that GameSpice Sim can own. Each class falls back to its script when its
## switch is off or the library lacks the class.

## The counts of `fc_shot_stats.gd` and the class of a miss; read at a match's start and at a reset.
static var shot_stats := true


static func bind_cvars(add_cvar: Callable) -> void:
	_bind(add_cvar, "sv_native_shot_stats", shot_stats, "GameSpice Sim counts the shots and classes the misses, from the next match", _set_shot_stats)


static func _bind(add_cvar: Callable, cvar: String, on: bool, what: String, changed: Callable) -> void:
	add_cvar.call(cvar, "1" if on else "0", "1: %s; 0: the script." % what, GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(changed)


static func _set_shot_stats(_old: String, value: String) -> void:
	shot_stats = value.to_float() >= 0.5


## A new [param cls] when [param on] and the library has it, else null for the script's path.
static func create(on: bool, cls: StringName) -> Object:
	return ClassDB.instantiate(cls) if on and ClassDB.class_exists(cls) else null

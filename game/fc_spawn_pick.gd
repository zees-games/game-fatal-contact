extends RefCounted
## gs-sim's spawn kernel, used for the occupancy count that gates a site, and the switch of the scatter pick, which is gs-spawn's own
## (`GSSpawnScoring.pick_scatter`): FC once forked it here, and the fork kept the old eight-draw loop that ignored enemies. Cvar `fc_spawn_native`
## 0 runs both in script. Typed loosely so a build whose gs-sim lacks the class still parses.

## Cvar `fc_spawn_native`: 0 counts occupancy and picks the site in script.
static var native := true
## gs-sim's spawn kernel, or null without the library (or with one older than the class).
static var _kernel: Object = ClassDB.instantiate(&"GSSimSpawnPick") if ClassDB.class_exists(&"GSSimSpawnPick") else null


## Whether the kernel is present.
static func has_kernel() -> bool:
	return _kernel != null


static func set_native(on: bool) -> void:
	native = on
	# By name on the script: a pinned gs-spawn older than its own switch ignores it.
	var scoring: Script = GSSpawnScoring
	scoring.set(&"native", on)


## How many of [param standing] stand within [param radius] of each site, or an empty array without the library.
static func occupancy(sites: PackedVector3Array, standing: PackedVector3Array, radius: float) -> PackedInt32Array:
	if _kernel == null:
		return PackedInt32Array()
	return _kernel.occupancy(sites, standing, radius)

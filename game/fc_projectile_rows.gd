extends RefCounted

## Rockets and grenades flown in gs-sim ([code]GSSimFlights[/code]), which sweeps them against the world and the
## hitboxes, bounces the fused ones and names the ones [FcProjectiles] must set off.

const FcGlassTrace := preload("fc_glass_trace.gd")

const CLASS := &"GSSimFlights"
## Metres a second into the floor below which a grenade rolls, and the speed it keeps each contact.
const ROLL_IMPACT := 2.5
const ROLL_KEEP := 0.93

var native: Object = null
## The id of the last projectile gs-sim was handed.
var _next_id := 0
# The trace [method _blocked] asks while gs-sim flies them.
var _trace: GSTrace = null
var _blocked_fn: Callable


func _init() -> void:
	native = ClassDB.instantiate(CLASS)
	_blocked_fn = _blocked
	# A grenade too slow to hop off the floor rolls along it.
	native.call(&"set_roll", ROLL_IMPACT, ROLL_KEEP)
	# Every sweep is made there, also before a layer has named its combat manager.
	native.call(&"set_combat", null, 0.12, 0.5, 0.05)
	native.call(&"trace_kinds", GSTraceFlat, GSTracePhysics, FcGlassTrace, GSMapGlassSight)


## Whose bodies every sweep meets from here on, and how it treats the shooter (`GSSimFlights.set_combat`).
func set_combat(combat: Object, thrown: float, inside: float, lift: float) -> void:
	native.call(&"set_combat", combat, thrown, inside, lift)


## The world ray of a trace with a script of its own (a map's or a mod's): empty for a
## miss, else the contact's point and normal, so gs-sim bounces and rolls a grenade off it as off the space.
# hot-script: hook the native tick does this itself; the script is for an override or a direct call. Per-tick work here: WRITE IT IN RUST.
func _blocked(from: Vector3, direction: Vector3, distance: float) -> PackedVector3Array:
	var hit := _trace._world_ray(from, direction, distance)
	return PackedVector3Array([hit.point, hit.normal]) if hit.ok() else PackedVector3Array()

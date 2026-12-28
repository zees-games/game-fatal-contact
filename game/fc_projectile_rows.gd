extends RefCounted

## Rockets and grenades flown in gs-sim ([code]GSSimFlights[/code]), which sweeps them against the world and the
## hitboxes, bounces the fused ones and names the ones [FcProjectiles] must set off.

const FcGlassTrace := preload("fc_glass_trace.gd")

const CLASS := &"GSSimFlights"
## Metres a second into the floor below which a grenade rolls, and the speed it keeps each contact.
const ROLL_IMPACT := 2.5
const ROLL_KEEP := 0.93

## What [method tick] says of a projectile (the class's constants).
const DUE := 1
const OVER := 3

var native: Object = null
var _next_id := 0
var _trace: GSTrace = null
var _blocked_fn: Callable
# What the rows were last told of a bounce.
var _bounce := -1.0
var _friction := -1.0
var _rest_speed := -1.0
var _max_bounces := -1


func _init() -> void:
	native = ClassDB.instantiate(CLASS)
	_blocked_fn = _blocked
	# A grenade too slow to hop off the floor rolls along it.
	native.call(&"set_roll", ROLL_IMPACT, ROLL_KEEP)
	# Every sweep is made there, also before a layer has named its combat manager.
	native.call(&"set_combat", null, 0.12, 0.5, 0.05)
	native.call(&"trace_kinds", GSTraceFlat, GSTracePhysics, FcGlassTrace, GSMapGlassSight)


## The id of the next projectile handed over.
func next_id() -> int:
	_next_id += 1
	return _next_id


## How a grenade bounces and stops; told on when it changes.
func set_bounce(bounce: float, friction: float, rest_speed: float, max_bounces: int) -> void:
	if bounce == _bounce and friction == _friction and rest_speed == _rest_speed and max_bounces == _max_bounces:
		return
	_bounce = bounce
	_friction = friction
	_rest_speed = rest_speed
	_max_bounces = max_bounces
	native.call(&"set_bounce", bounce, friction, rest_speed, max_bounces)


## Whose bodies every sweep meets from here on, and how it treats the shooter (`GSSimFlights.set_combat`).
func set_combat(combat: Object, thrown: float, inside: float, lift: float) -> void:
	native.call(&"set_combat", combat, thrown, inside, lift)


## Flies every row one tick: `[index, what]` pairs, last launched first. [param shots] has the hitbox sets posed for now.
# native-twin: GSSimFlights.fly
func tick(delta: float, gravity: float, damp: float, shots: Object, trace: GSTrace) -> PackedInt32Array:
	_trace = trace
	var acts: PackedInt32Array = native.fly(delta, gravity, damp, shots, trace, _blocked_fn)
	_trace = null
	return acts


## The world ray of a trace with a script of its own (a map's or a mod's): empty for a
## miss, else the contact's point and normal, so gs-sim bounces and rolls a grenade off it as off the space.
func _blocked(from: Vector3, direction: Vector3, distance: float) -> PackedVector3Array:
	var hit := _trace._world_ray(from, direction, distance)
	return PackedVector3Array([hit.point, hit.normal]) if hit.ok() else PackedVector3Array()

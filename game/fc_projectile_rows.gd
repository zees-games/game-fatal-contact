extends RefCounted

## Rockets and grenades flown in gs-sim ([code]GSSimFlights[/code]), which bounces the fused ones off the world too and
## names the few [FcProjectiles] must sweep or set off.

const FcGlassTrace := preload("fc_glass_trace.gd")

const CLASS := &"GSSimFlights"
## Metres a second into the floor below which a grenade rolls, and the speed it keeps each contact.
const ROLL_IMPACT := 2.5
const ROLL_KEEP := 0.93

## What [method tick] says of a projectile (the class's constants).
const DUE := 1
const SWEEP := 2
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


## Flies every row one tick: `[index, what]` pairs, last launched first. [param shots] has the hitbox sets posed for now.
func tick(delta: float, gravity: float, damp: float, shots: Object, trace: GSTrace) -> PackedInt32Array:
	_trace = trace
	var space: PhysicsDirectSpaceState3D = null
	var mask := 0
	var rids: Array[RID] = []
	var blocked := Callable()
	var observer := Callable()
	if trace != null:
		observer = trace.ray_observer
		if _plain_physics(trace):
			var world := trace.get(&"_world") as World3D
			space = world.direct_space_state if world != null else null
			mask = trace.get(&"collision_mask")
			rids.assign(trace.get(&"exclude_rids"))
		else:
			blocked = _blocked_fn
	var acts: PackedInt32Array = native.call(&"tick", delta, gravity, damp, shots, space, mask, rids, blocked, observer)
	_trace = null
	return acts


## Whether a world ray of [param trace] is one plain query of its space, which gs-sim can make itself.
func _plain_physics(trace: GSTrace) -> bool:
	var kind: Script = trace.get_script()
	if kind == GSTracePhysics:
		return true
	var glass := trace as FcGlassTrace
	return glass != null and kind == FcGlassTrace and (glass.glass == null or glass.glass.glass_mask == 0)


## The world ray of any other trace (an analytic map, or one whose mask depends on where the ray starts): empty for a
## miss, else the contact's point and normal, so gs-sim bounces and rolls a grenade off it as off the space.
func _blocked(from: Vector3, direction: Vector3, distance: float) -> PackedVector3Array:
	var hit := _trace._world_ray(from, direction, distance)
	return PackedVector3Array([hit.point, hit.normal]) if hit.ok() else PackedVector3Array()

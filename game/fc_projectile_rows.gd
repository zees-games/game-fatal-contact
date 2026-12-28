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
# Whether the rows fly over a flat map, and whether they know a jail cell.
var _on_flat := false
var _in_cell := false


func _init() -> void:
	native = ClassDB.instantiate(CLASS)
	_blocked_fn = _blocked
	# A grenade too slow to hop off the floor rolls along it.
	native.call(&"set_roll", ROLL_IMPACT, ROLL_KEEP)
	# Every sweep is made there, also before a layer has named its combat manager.
	native.call(&"set_combat", null, 0.12, 0.5, 0.05)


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
func tick(delta: float, gravity: float, damp: float, shots: Object, trace: GSTrace) -> PackedInt32Array:
	_trace = trace
	var space: PhysicsDirectSpaceState3D = null
	var mask := 0
	var rids: Array[RID] = []
	var blocked := Callable()
	var observer := Callable()
	if trace != null:
		observer = trace.ray_observer
		var flat := trace as GSTraceFlat
		if flat != null and flat.get_script() == GSTraceFlat and flat.is_native():
			flat.prepare()
			native.call(&"flat_world", true, flat.get(&"_bvh"), flat.get(&"_corners"), flat.floor_y)
			_on_flat = true
		elif _in_space(trace):
			var world := trace.get(&"_world") as World3D
			space = world.direct_space_state if world != null else null
			mask = trace.get(&"collision_mask")
			rids.assign(trace.get(&"exclude_rids"))
		else:
			blocked = _blocked_fn
		if _on_flat and (blocked.is_valid() or flat == null):
			_on_flat = false
			native.call(&"flat_world", false, null, PackedVector3Array(), 0.0)
	var acts: PackedInt32Array = native.call(&"tick", delta, gravity, damp, shots, space, mask, rids, blocked, observer)
	_trace = null
	return acts


## Whether a world ray of [param trace] is a query of its space that gs-sim can make itself: the plain trace, or the
## jail's, whose mask depends on whether the ray starts in the cell.
func _in_space(trace: GSTrace) -> bool:
	var kind: Script = trace.get_script()
	var glass: GSMapGlassSight = null
	if kind == FcGlassTrace:
		glass = (trace as FcGlassTrace).glass
	elif kind != GSTracePhysics:
		return false
	if glass == null or glass.glass_mask == 0:
		if _in_cell:
			_in_cell = false
			native.call(&"cell", 0, 0, Vector3.ZERO, 0.0, false)
		return true
	if glass.get_script() != GSMapGlassSight:
		return false
	_in_cell = true
	native.call(&"cell", glass.glass_mask, glass.world_mask, glass.centre, glass.radius, glass.block_shots)
	return true


## The world ray of a trace with a script of its own (a map's or a mod's): empty for a
## miss, else the contact's point and normal, so gs-sim bounces and rolls a grenade off it as off the space.
func _blocked(from: Vector3, direction: Vector3, distance: float) -> PackedVector3Array:
	var hit := _trace._world_ray(from, direction, distance)
	return PackedVector3Array([hit.point, hit.normal]) if hit.ok() else PackedVector3Array()

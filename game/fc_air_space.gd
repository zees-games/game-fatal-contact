extends Node
## The sky over an imported map, for aircraft. A Source map is shut in a box of invisible sky brushes (60 m over
## the ground on omaha-v2), and a jet flown into one is wrecked. Aircraft collide with a copy of the world
## without the box's walls and ceiling instead, so they leave the map and come back, as in Battlefield 3.
## Nothing else touches the copy: it has a layer of its own, and the world body is as it was.

## Collision layer of the copy (fc_bsp_map.gd's SKY_BIT is the one below).
const LAYER := 1 << 22
## The combat area past the sky box, metres: beyond it, or this far under the map, an aircraft or a player is lost.
const SIDES := 1500.0
const ABOVE := 1200.0
const UNDER := 30.0
## How far past the sky box an aircraft flies before it is told to turn back, metres.
const WARN_SIDES := 250.0
const WARN_ABOVE := 500.0
## How far inside the sky box an aircraft already counts as out of it, so a wall is open before it is met.
const EDGE := 4.0

var area := AABB()

var _world: CollisionObject3D = null
var _copy: StaticBody3D = null
var _sky := AABB()


## Lets [param body] through [param world]'s sky. False where the world has none, and nothing changes.
func open(world: Node, body: PhysicsBody3D) -> bool:
	if body == null or not prepare(world):
		return false
	body.add_collision_exception_with(_world)
	body.collision_mask |= LAYER
	return true


## Copies [param world] once. False where it has no sky box.
func prepare(world: Node) -> bool:
	if not (world is CollisionObject3D):
		return false
	if world != _world:
		_build(world as CollisionObject3D)
	return _copy != null


## Whether one of [param vehicles] is out of the sky box, or about to be: over the ceiling its ground rays meet the
## copy, so they do not stand it on the box. [param sim] is a GSSimVehicleMatch.
func watch(sim: Object, vehicles: Array) -> bool:
	return _copy != null and sim.watch_sky(vehicles, _sky, EDGE, LAYER)


## Whether an aircraft at [param at] should be told it is leaving the combat area.
func warns(at: Vector3) -> bool:
	return _copy != null and (at.y > _sky.end.y + WARN_ABOVE or at.x < _sky.position.x - WARN_SIDES
			or at.x > _sky.end.x + WARN_SIDES or at.z < _sky.position.z - WARN_SIDES or at.z > _sky.end.z + WARN_SIDES)


## Takes the sky walls out of [param trace]'s way, or puts them back: it meets the copy instead of the world.
## Shots at or from an aircraft outside the box are stopped by the ground and buildings only.
func shots_pass(trace: GSTrace, on: bool) -> void:
	if _copy == null or trace == null:
		return
	var without: Array[RID] = trace.exclude_rids.duplicate()
	without.erase(_world.get_rid())
	if on:
		without.append(_world.get_rid())
		trace.collision_mask |= LAYER
	else:
		trace.collision_mask &= ~LAYER
	trace.exclude_rids = without


## The same for a client's drawn shots (fc-weapons' shot effects: tracers, sparks, marks): they keep what they leave
## out already (their carrier's body), and leave the sky walled world out while [param on].
func draws_pass(shot_fx: Object, on: bool) -> void:
	if _copy == null or shot_fx == null or not (&"exclude" in shot_fx):
		return
	var without: Array[RID] = shot_fx.get(&"exclude")
	var world := _world.get_rid()
	if on:
		if not without.has(world):
			without.append(world)
		shot_fx.set(&"collision_mask", int(shot_fx.get(&"collision_mask")) | LAYER)
	elif without.has(world):
		without.erase(world)


## The world body an open sky ray leaves out, so it meets the copy.
func world_rid() -> RID:
	return _world.get_rid() if _copy != null else RID()


## Whether [param at] is past the combat area. Never, over a map with no sky box.
func lost(at: Vector3) -> bool:
	return _copy != null and (at.y < area.position.y or at.y > area.end.y
			or at.x < area.position.x or at.x > area.end.x or at.z < area.position.z or at.z > area.end.z)


func _build(world: CollisionObject3D) -> void:
	_world = world
	if _copy != null:
		remove_child(_copy)
		_copy.queue_free()
		_copy = null
		area = AABB()
	var shapes: Array[CollisionShape3D] = []
	var sky: Array[CollisionShape3D] = []
	var bounds := AABB()
	for child: Node in world.get_children():
		var shape := child as CollisionShape3D
		if shape == null or shape.shape == null:
			continue
		if shape.get_meta(&"hull_kind", "") != "sky" or not (shape.shape is ConvexPolygonShape3D):
			shapes.append(shape)
			continue
		var box := _box(shape)
		bounds = box if sky.is_empty() else bounds.merge(box)
		sky.append(shape)
	if sky.is_empty():
		return
	# The box's floor is the ground on maps like this: it stays.
	for shape in sky:
		var box := _box(shape)
		if box.end.y <= bounds.position.y + 1.5:
			shapes.append(shape)
	_copy = StaticBody3D.new()
	_copy.name = "AirSolid"
	_copy.collision_layer = LAYER
	_copy.collision_mask = 0
	_carry(world, _copy)
	for group in world.get_groups():
		_copy.add_to_group(group)
	for shape in shapes:
		var mine := CollisionShape3D.new()
		mine.shape = shape.shape
		mine.transform = world.global_transform * shape.transform
		_carry(shape, mine)
		_copy.add_child(mine)
	add_child(_copy)
	_sky = bounds
	area = AABB(bounds.position - Vector3(SIDES, UNDER, SIDES), bounds.size + Vector3(SIDES * 2.0, ABOVE + UNDER, SIDES * 2.0))


func _box(shape: CollisionShape3D) -> AABB:
	var points := (shape.shape as ConvexPolygonShape3D).points
	var at := shape.global_transform
	var box := AABB(at * points[0], Vector3.ZERO)
	for point in points:
		box = box.expand(at * point)
	return box


## What a hit reads off a body or a shape (its material) goes with the copy.
func _carry(from: Node, to: Node) -> void:
	for key in from.get_meta_list():
		to.set_meta(key, from.get_meta(key))

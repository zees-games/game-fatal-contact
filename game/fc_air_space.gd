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

var area := AABB()

var _world: CollisionObject3D = null
var _copy: StaticBody3D = null


## Lets [param body] through [param world]'s sky. False where the world has none, and nothing changes.
func open(world: Node, body: PhysicsBody3D) -> bool:
	if not (world is CollisionObject3D) or body == null:
		return false
	if world != _world:
		_build(world as CollisionObject3D)
	if _copy == null:
		return false
	body.add_collision_exception_with(_world)
	body.collision_mask |= LAYER
	return true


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
	for shape in shapes:
		var mine := CollisionShape3D.new()
		mine.shape = shape.shape
		mine.transform = world.global_transform * shape.transform
		_copy.add_child(mine)
	add_child(_copy)
	area = AABB(bounds.position - Vector3(SIDES, UNDER, SIDES), bounds.size + Vector3(SIDES * 2.0, ABOVE + UNDER, SIDES * 2.0))


func _box(shape: CollisionShape3D) -> AABB:
	var points := (shape.shape as ConvexPolygonShape3D).points
	var at := shape.global_transform
	var box := AABB(at * points[0], Vector3.ZERO)
	for point in points:
		box = box.expand(at * point)
	return box

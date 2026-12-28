extends RefCounted
## The hulls of a converted map's own list that its physics props replace (a row's `drop` in `phys_props`): switched off
## in the map's solid on every end, so no invisible wall stays where a crate stood, and kept on it as that prop's shape.
## The map editor's layer changes the rows ([method merge_rows]): a hull whose prop is static again is switched back on.

const FcMapLayer := preload("../game/fc_map_layer.gd")

## On the map's solid while it has physics props: the rows, and for each row the hulls (points, in metres) that were its static self.
const ROWS := &"phys_rows"
const HULLS := &"phys_hulls"
## On every converted map's solid: its shapes in the document's order (the glass is freed later, so not by place), the
## document's own rows, and the shapes switched off here.
const SHAPES := &"phys_shapes"
const BASE := &"phys_base"
const OFF := &"phys_off"


## The rows of [param manifest]'s physics props; none when this build cannot run them, and then no hull is dropped.
static func rows(manifest: Dictionary) -> Array:
	var found: Variant = manifest.get("phys_props")
	return found if found is Array and GSPropPhysField.available() else []


## Switches the replaced hulls of [param body] off, one shape per hull in the list's order (they stay children: the sky and the
## glass keep their places in that order). Returns [param body].
static func take(body: StaticBody3D, manifest: Dictionary) -> StaticBody3D:
	if not GSPropPhysField.available():
		return body
	body.set_meta(SHAPES, body.get_children())
	body.set_meta(BASE, rows(manifest))
	body.set_meta(OFF, [])
	_switch_hulls(body, rows(manifest), str(manifest.get("id")))
	return body


## The rows [param body] has now, the editor's changes in them; [param otherwise] for a solid that never took any.
static func rows_on(body: Variant, otherwise: Array = []) -> Array:
	if not is_instance_valid(body) or not (body as Node).has_meta(SHAPES):
		return otherwise
	return (body as Node).get_meta(ROWS, [])


## Puts the map editor's changes for [param map_id] on [param body]'s rows and hulls, or takes them off again. Each end does
## it for itself, the server from its file or its layer ([param authority]) and a client from the layer it is sent. Whether
## anything changed: then the props have to be built again.
static func merge_rows(body: Node3D, map_id: String, authority: bool) -> bool:
	if not body.has_meta(SHAPES):
		return false
	var found: Array = body.get_meta(BASE)
	if FcMapLayer.has_phys(map_id, authority):
		found = FcMapLayer.phys_rows(found, map_id, _solid_boxes(body), authority)
	if found == rows_on(body):
		return false
	_switch_hulls(body, found, map_id)
	return true


static func _switch_hulls(body: Node3D, found: Array, map_id: String) -> void:
	for shape: Variant in body.get_meta(OFF) as Array:
		if is_instance_valid(shape):
			(shape as CollisionShape3D).disabled = false
	var shapes: Array = body.get_meta(SHAPES)
	var off := []
	var hulls := []
	for row: Dictionary in found:
		var own := []
		for index: Variant in row.get("drop", []) as Array:
			var shape: Variant = shapes[int(index)] if int(index) >= 0 and int(index) < shapes.size() else null
			if not is_instance_valid(shape) or not shape is CollisionShape3D or not (shape as CollisionShape3D).shape is ConvexPolygonShape3D:
				GSLog.warn("arena.maps", "a prop replaces a hull the map does not have", {"map": map_id, "hull": index})
				continue
			(shape as CollisionShape3D).disabled = true
			off.append(shape)
			own.append(((shape as CollisionShape3D).shape as ConvexPolygonShape3D).points)
		hulls.append(own)
	body.set_meta(OFF, off)
	if found.is_empty():
		body.remove_meta(ROWS)
		body.remove_meta(HULLS)
	else:
		body.set_meta(ROWS, found)
		body.set_meta(HULLS, hulls)


## The map's hulls as the editor's layer reads them, `[x, y, z, sx, sy, sz, yaw]` each in the document's order; an empty one for
## a shape no prop may replace: the sky, glass that is gone, a mover's own hulls, anything not a hull.
static func _solid_boxes(body: Node3D) -> Array:
	var off: Array = body.get_meta(OFF)
	var out := []
	for shape: Variant in body.get_meta(SHAPES) as Array:
		var box := []
		if is_instance_valid(shape) and shape is CollisionShape3D and not (shape as Node).has_meta(&"hull_kind"):
			var at := shape as CollisionShape3D
			var hull := at.shape as ConvexPolygonShape3D
			if hull != null and not hull.points.is_empty() and (not at.disabled or off.has(at)):
				var bounds := _hull_bounds(hull.points, at.transform)
				var mid := bounds.get_center()
				box = [mid.x, mid.y, mid.z, bounds.size.x, bounds.size.y, bounds.size.z, 0.0]
		out.append(box)
	return out


static func _hull_bounds(points: PackedVector3Array, frame: Transform3D) -> AABB:
	var out := AABB(frame * points[0], Vector3.ZERO)
	for point in points:
		out = out.expand(frame * point)
	return out

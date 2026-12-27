extends RefCounted
## The hulls of a converted map's own list that its physics props replace (a row's `drop` in `phys_props`): switched off
## in the map's solid on every end, so no invisible wall stays where a crate stood, and kept on it as that prop's shape.

## On the map's solid: the rows, and for each row the hulls (points, in metres) that were its static self.
const ROWS := &"phys_rows"
const HULLS := &"phys_hulls"


## The rows of [param manifest]'s physics props; none when this build cannot run them, and then no hull is dropped.
static func rows(manifest: Dictionary) -> Array:
	var found: Variant = manifest.get("phys_props")
	return found if found is Array and GSPropPhysField.available() else []


## Switches the replaced hulls of [param body] off, one shape per hull in the list's order (they stay children: the sky and the
## glass are found by their place). Returns [param body].
static func take(body: StaticBody3D, manifest: Dictionary) -> StaticBody3D:
	var found := rows(manifest)
	if found.is_empty():
		return body
	var hulls := []
	for row: Dictionary in found:
		var own := []
		for index: Variant in row.get("drop", []) as Array:
			var shape := body.get_child(int(index)) as CollisionShape3D if int(index) >= 0 and int(index) < body.get_child_count() else null
			if shape == null or not shape.shape is ConvexPolygonShape3D:
				GSLog.warn("arena.maps", "a prop replaces a hull the map does not have", {"map": str(manifest.get("id")), "hull": index})
				continue
			shape.disabled = true
			own.append((shape.shape as ConvexPolygonShape3D).points)
		hulls.append(own)
	body.set_meta(ROWS, found)
	body.set_meta(HULLS, hulls)
	return body

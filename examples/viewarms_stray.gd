extends RefCounted
## headless_viewarms' "nothing drawn in the first-person view apart from the gun and the arms" measure, split out for the
## file size gate.

## The real match judge saw a small dark gun-shaped piece hang in the air right of the LMG's muzzle, at the same place on
## the screen in every first-person frame while the world moved behind it (FC lane B rm11 to rm13, lmg D2, 2026-12-18): a
## part of the held model's subtree drawn apart from the gun. Every visible mesh under the view model must touch, on the
## screen, the box of the rest of the gun (within STRAY_GAP of the screen's height).
const STRAY_GAP := 0.03
## Meshes smaller than this (a share of the screen's height) are effects' sparks, not parts.
const STRAY_MIN := 0.004


static func check(suite: Node, id: StringName) -> void:
	var vm: AwViewModel = suite._client.get("view_model")
	var camera: Camera3D = suite._client.get("player").camera
	var weapon: Node3D = vm.get(&"_weapon") if vm != null else null
	if weapon == null:
		return
	var size := camera.get_viewport().get_visible_rect().size
	var parts: Array[Array] = []  # [path, screen rect]
	for node in vm.find_children("*", "GeometryInstance3D", true, false):
		var g := node as GeometryInstance3D
		if not g.is_visible_in_tree() or (g.layers & camera.cull_mask) == 0:
			continue
		var r := _drawn(camera, g, size)
		if r.size.y < 0.0 or maxf(r.size.x, r.size.y) < STRAY_MIN:
			continue
		parts.append([str(vm.get_path_to(g)), r])
	var apart: Array[String] = []
	for i in parts.size():
		var rest := Rect2()
		var first := true
		for j in parts.size():
			if j == i:
				continue
			rest = parts[j][1] if first else rest.merge(parts[j][1])
			first = false
		if first:
			continue
		var r: Rect2 = parts[i][1]
		if not rest.grow(STRAY_GAP).intersects(r):
			apart.append("%s at %.2f, %.2f size %.3f x %.3f" % [parts[i][0], r.get_center().x, r.get_center().y, r.size.x, r.size.y])
	suite._check(apart.is_empty(), "%s hip: every drawn part of the held gun touches the rest of it on the screen (%d parts, %d apart)" % [id, parts.size(), apart.size()], "; ".join(apart))


## [param g]'s box as drawn, in shares of the screen; a negative height when any corner is behind the eye.
static func _drawn(camera: Camera3D, g: GeometryInstance3D, size: Vector2) -> Rect2:
	var box := g.get_aabb()
	var out := Rect2()
	for i in 8:
		var p := g.global_transform * box.get_endpoint(i)
		if camera.is_position_behind(p):
			return Rect2(0, 0, 0, -1)
		var s := camera.unproject_position(p) / size
		out = Rect2(s, Vector2.ZERO) if i == 0 else out.expand(s)
	return out


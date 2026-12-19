extends RefCounted

## The first-person weapon model's own faults, for tools/anim_review.gd (docs/anim-review.md, "Model checks"): what the
## footage review (MASTER.md theme D) found by eye, measured on the built view model so a capture fails on it. Only
## measures; the fixes belong to the models. Distances in world metres, the weapon being drawn full size.

## Mesh parts whose names say they are effects, not the gun (a muzzle flash quad, a tracer, an ejected case).
const FX_NAMES: PackedStringArray = ["flash", "muzzle", "tracer", "shell", "smoke", "spark", "laser", "beam"]
## Parts smaller than this (largest side, metres) are left out of the floating-part test: a screw or a sight dot.
const TINY_M := 0.01


## Every visible mesh part under [param root] that is not an effect.
static func parts(root: Node3D) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if root == null:
		return out
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m.mesh == null or not m.is_visible_in_tree() or _is_fx(m):
			continue
		out.append(m)
	return out


static func _is_fx(m: MeshInstance3D) -> bool:
	var label := String(m.name).to_lower()
	for word in FX_NAMES:
		if label.contains(word):
			return true
	return false


## A part's box in world space (the box round its eight transformed corners).
static func world_box(m: MeshInstance3D) -> AABB:
	return m.global_transform * m.mesh.get_aabb()


## The union of [param ms]' world boxes (an empty AABB when there are none).
static func union_box(ms: Array[MeshInstance3D]) -> AABB:
	var box := AABB()
	var first := true
	for m in ms:
		box = world_box(m) if first else box.merge(world_box(m))
		first = false
	return box


## How far [param p] is from the nearest part's own box (0 inside one), measured in the part's space and taken back to world,
## so a rotated part is not judged by a fat world box.
static func gap_to_parts(p: Vector3, ms: Array[MeshInstance3D]) -> float:
	var best := INF
	for m in ms:
		var local := m.global_transform.affine_inverse() * p
		var box := m.mesh.get_aabb()
		var near := local.clamp(box.position, box.end)
		best = minf(best, p.distance_to(m.global_transform * near))
	return best


static func _box_gap(a: AABB, b: AABB) -> float:
	var d := Vector3(maxf(maxf(a.position.x - b.end.x, b.position.x - a.end.x), 0.0),
		maxf(maxf(a.position.y - b.end.y, b.position.y - a.end.y), 0.0),
		maxf(maxf(a.position.z - b.end.z, b.position.z - a.end.z), 0.0))
	return d.length()


## The model facts that do not change over a clip, measured once per built weapon:
##   flat        every surface of the gun is an untextured colour (the flat-blue SMG)
##   primitive   a part of the gun is an engine primitive (box, cylinder): a placeholder (the grey-slab derringer)
##   float_gap   the widest gap (m) between a part of the holder (gun, magazine, sight, attachments) and every other part,
##               with float_part naming it (a floating scope ring or magazine)
##   extra_len   the longest visible mesh in the view model outside the holder, as a share of the gun's length, with extra_part
##               naming it (a second minigun beside the held one)
static func model_facts(view: Node3D, weapon: Node3D) -> Dictionary:
	var out := {"flat": false, "primitive": "", "float_gap": 0.0, "float_part": "", "extra_len": 0.0, "extra_part": ""}
	var gun := parts(weapon)
	if gun.is_empty():
		return out
	var textured := false
	for m in gun:
		if m.mesh is PrimitiveMesh and out["primitive"] == "":
			out["primitive"] = String(m.name)
		for s in m.mesh.get_surface_count():
			var mat := m.get_active_material(s)
			if mat != null and (not (mat is BaseMaterial3D) or (mat as BaseMaterial3D).albedo_texture != null):
				textured = true
	out["flat"] = not textured
	var holder := weapon.get_parent() as Node3D
	var held := parts(holder) if holder != null else gun
	for m in held:
		var box := world_box(m)
		if held.size() < 2 or box.get_longest_axis_size() < TINY_M:
			continue
		var gap := INF
		for o in held:
			if o != m:
				gap = minf(gap, _box_gap(box, world_box(o)))
		if gap > float(out["float_gap"]):
			out["float_gap"] = snappedf(gap, 0.0001)
			out["float_part"] = String(m.name)
	var length := union_box(gun).get_longest_axis_size()
	if view != null and length > 0.0:
		for m in parts(view):
			if holder != null and (m == holder or holder.is_ancestor_of(m)):
				continue
			var share := world_box(m).get_longest_axis_size() / length
			if share > float(out["extra_len"]):
				out["extra_len"] = snappedf(share, 0.001)
				out["extra_part"] = String(m.name)
	return out


## The gun's box in camera space ([param to_cam]), from its parts' corners: [lo, hi], or [] with no parts.
static func camera_box(to_cam: Transform3D, ms: Array[MeshInstance3D]) -> Array[Vector3]:
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for m in ms:
		var box := m.mesh.get_aabb()
		var into := to_cam * m.global_transform
		for c in 8:
			var p := into * box.get_endpoint(c)
			lo = lo.min(p)
			hi = hi.max(p)
	if lo == Vector3.INF:
		return []
	return [lo, hi]


## How turned the gun is from pointing into the view: its widest extent across the screen (x or y) over its extent in
## depth. A hip rifle runs away from the eye (well under 1); one turned sideways or standing up reads 2 and more.
static func across_ratio(lo: Vector3, hi: Vector3) -> float:
	var size := hi - lo
	return maxf(size.x, size.y) / maxf(size.z, 0.001)


## The share of the screen the gun's camera-space box covers (its projected rectangle, clipped to the screen).
static func screen_share(cam: Camera3D, lo: Vector3, hi: Vector3) -> float:
	var rect := cam.get_viewport().get_visible_rect()
	var from := Vector2.INF
	var to := -Vector2.INF
	for c in 8:
		var p := Vector3(hi.x if c & 1 != 0 else lo.x, hi.y if c & 2 != 0 else lo.y, hi.z if c & 4 != 0 else lo.z)
		if p.z > -cam.near:
			p.z = -cam.near  # a corner behind the near plane projects from the plane
		var s := cam.unproject_position(cam.global_transform * p)
		from = from.min(s)
		to = to.max(s)
	var shown := Rect2(from, to - from).intersection(rect)
	return shown.get_area() / maxf(rect.get_area(), 1.0)


static func vec(p: Vector3) -> Array:
	return [snappedf(p.x, 0.0001), snappedf(p.y, 0.0001), snappedf(p.z, 0.0001)]


## The upper arm held straight out sideways and level: a T-pose (no IK applied).
## An arm folded to its shoulder (a one-hand grip's hidden arm, gs-player-char 28) is not drawn: its rest direction is no pose.
static func straight_out(to_cam: Transform3D, at: Dictionary, side: String) -> bool:
	var upper: Vector3 = (at["LowerArm" + side] as Vector3) - (at["UpperArm" + side] as Vector3)
	if upper.length() < 0.01:
		return false
	var dir: Vector3 = (to_cam.basis * upper).normalized()
	if absf(dir.x) <= 0.95 or absf(dir.y) >= 0.2:
		return false
	# A whole arm out sideways is the rest pose; an elbow out with the forearm turned down or in is a reach (a reload's hand going to a pouch).
	var fore: Vector3 = (at["Middle1" + side] as Vector3) - (at["LowerArm" + side] as Vector3)
	if fore.length() < 0.01:
		return true
	var fdir: Vector3 = (to_cam.basis * fore).normalized()
	return absf(fdir.x) > 0.9 and absf(fdir.y) < 0.3


## How far inside the near plane plus the arm's own radius any visible point of an arm reaches (positive is a cut).
static func near_depth(cam: Camera3D, at: Dictionary, radius: float, size: Vector2) -> float:
	var worst := -1.0
	for side in [".R", ".L"]:
		for seg in [["UpperArm", "LowerArm"], ["LowerArm", "Middle1"]]:
			for k in 6:
				var p: Vector3 = (at[seg[0] + side] as Vector3).lerp(at[seg[1] + side], float(k) / 5.0)
				var depth := -(cam.global_transform.affine_inverse() * p).z
				if depth <= 0.0:
					continue
				var px := cam.unproject_position(p)
				if px.x < 0.0 or px.y < 0.0 or px.x > size.x or px.y > size.y:
					continue
				worst = maxf(worst, cam.near + radius - depth)
	return worst


## Whether any of an arm's elbow-to-hand line is on screen: the free arm of a one-handed weapon hangs out of view, posed or not.
static func arm_seen(cam: Camera3D, at: Dictionary, size: Vector2, side: String) -> bool:
	for k in 5:
		var p: Vector3 = (at["LowerArm" + side] as Vector3).lerp(at["Middle1" + side], float(k) / 4.0)
		if cam.is_position_behind(p):
			continue
		var px := cam.unproject_position(p)
		if px.x >= 0.0 and px.y >= 0.0 and px.x <= size.x and px.y <= size.y:
			return true
	return false


## The support target in the gun's own space: the hands are posed in a frame shrunk toward the eye (AwHandsFrame, life-size
## hands), so grip.support_world() lies on the same eye ray as the gun's fore-end but nearer, and measured against the gun's
## parts it read 0.3-0.7 m "off" on a hand that sat on the fore-end on screen (lane B5a 2026-12-18).
static func support_on_gun(view, grip: GSViewGrip) -> Vector3:
	var animated = view.get("_animated") if view != null else null
	var frame = view.get("_hands_frame") if view != null else null
	if animated is Node3D and frame != null and grip.anchor == frame and (view as Node3D).is_inside_tree():
		return (view as Node3D).global_transform * (animated as Node3D).transform * grip.support
	return grip.support_world()

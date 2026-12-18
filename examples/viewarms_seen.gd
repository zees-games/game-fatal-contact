extends RefCounted
## headless_viewarms' "is the support glove seen" measure, split out for the file size gate.

## The arms draw at the gun's depth (FcViewArms.drawn_depth) with the depth test on, so a support hand seated on the far side
## of a fore-end is hidden by the gun's own faces: the real match showed a sleeve ending under the receiver and no glove on
## the rifle, SMG, LMG, launcher and revolver (FC judge rm11: rifle D3, smg D1, lmg D2, launcher D1, revolver D2) while
## reach, pixel and contact all passed. Share of the support glove's points (wrist, every finger joint, every tip) the eye
## sees past the gun's triangles, at the arms' drawn depth.
const SEEN_SHARE := 0.4

## Guns checked: the six the real-match judge rounds film.
const WEAPONS: Array[StringName] = [&"rifle", &"smg", &"lmg", &"launcher", &"revolver", &"shotgun"]


static func check(suite: Node, id: StringName) -> void:
	if not id in WEAPONS:
		return
	var s := measure(suite._client, Callable(suite, &"_weapon_tris"))
	if not suite._check(not s.is_empty(), "%s hip: a support hand is drawn" % id):
		return
	print("  %s hip support glove: %s" % [id, s.line])
	suite._check(s.share >= SEEN_SHARE, "%s hip: the support glove is seen, not hidden behind the gun (%.0f%% of its points in sight, at least %.0f%%)" % [id, s.share * 100.0, SEEN_SHARE * 100.0], s.line)


## {share, line} for the drawn support hand, or {} when none is drawn. [param tris_of] is headless_viewarms' _weapon_tris.
static func measure(client: Node, tris_of: Callable) -> Dictionary:
	var arms: Node3D = client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var hands := held.hands()
	if hands.size() < 2 or not hands[1].is_visible_in_tree():
		return {}
	var hand: GSViewHand = hands[1]
	var vm: Node = client.get("view_model")
	var tris: PackedVector3Array = tris_of.call(vm.get(&"_weapon"))
	var k: float = arms.get(&"_depth")
	var eye: Camera3D = client.get("player").camera
	var cam := eye.global_transform
	var screen := eye.get_viewport().get_visible_rect() if eye.get_viewport() != null else Rect2()
	var points: Array[Vector3] = [hand.global_position]
	var skeleton: Skeleton3D = hand.get(&"_skeleton")
	for chain: Array in hand.get(&"_joints"):
		for bone in chain:
			points.append(skeleton.global_transform * skeleton.get_bone_global_pose(int(bone)).origin)
	for finger: StringName in GSViewHand.FINGERS:
		points.append(hand.global_transform * hand.tip(finger))
	var seen := 0
	var off := 0
	for p in points:
		var drawn := cam * ((cam.affine_inverse() * p) * k)
		# Off the screen (below its bottom edge, the real match's sleeve ending under the frame) is as unseen as behind the gun.
		if screen.has_area() and (eye.is_position_behind(drawn) or not screen.has_point(eye.unproject_position(drawn))):
			off += 1
		elif not _blocked(tris, cam.origin, drawn):
			seen += 1
	var share := float(seen) / float(points.size())
	return {"share": share, "line": "%d of %d points seen, %d off the screen, depth x%.2f" % [seen, points.size(), off, k]}


## Whether a gun triangle crosses the sight line from [param eye] to 2 mm short of [param at].
static func _blocked(tris: PackedVector3Array, eye: Vector3, at: Vector3) -> bool:
	var end := at + (eye - at).normalized() * 0.002
	for i in range(0, tris.size(), 3):
		if Geometry3D.segment_intersects_triangle(eye, end, tris[i], tris[i + 1], tris[i + 2]) != null:
			return true
	return false

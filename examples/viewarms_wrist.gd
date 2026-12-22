extends RefCounted
## headless_viewarms' measure of the wrist: how far each drawn hand is bent from its own forearm (degrees). The hand is turned by the
## gun's axes and its pose alone and the forearm by the elbow's pole, so nothing kept them in line: the glove's cuff pointed one way and the
## sleeve left the middle of the hand another (owner's footage 12-20 and 12-21, almost every gun).

const SIDES: Array[String] = ["R", "L"]


## Keeps in [param worst] the largest bend of each hand ("bend_R", "bend_L") on this frame, with where the elbow sat in the eye's frame.
static func note(worst: Dictionary, held: GSPlayerViewArms, skeleton: Skeleton3D, camera: Camera3D, two_hands: bool) -> void:
	var hands := held.hands()
	for i in mini(hands.size(), 2 if two_hands else 1):
		var side := SIDES[i]
		var low := skeleton.find_bone("LowerArm." + side)
		var end := skeleton.find_bone("Middle1." + side)
		if low < 0 or end < 0:
			continue
		var elbow := skeleton.global_transform * skeleton.get_bone_global_pose(low).origin
		var wrist := skeleton.global_transform * skeleton.get_bone_global_pose(end).origin
		var bend := bend_deg(hands[i].global_transform.basis.y, wrist - elbow)
		var root := skeleton.find_bone("UpperArm." + side)
		var shoulder := skeleton.global_transform * skeleton.get_bone_global_pose(root).origin
		var best := best_deg(shoulder, elbow, wrist, hands[i].global_transform.basis.y)
		worst["best_" + side] = maxf(best, float(worst.get("best_" + side, -1.0)))
		if bend > float(worst.get("bend_" + side, -1.0)):
			worst["bend_" + side] = bend
			var eye := camera.global_transform.basis.orthonormalized().inverse()
			worst["bend_at_" + side] = "fingers %s forearm %s" % [(eye * hands[i].global_transform.basis.y).normalized().snapped(Vector3.ONE * 0.01), (eye * (wrist - elbow)).normalized().snapped(Vector3.ONE * 0.01)] + " clear turn %.0f depth %.3f" % [held._turn_right if i == 0 else held._turn_left, held.arm_depth_right if i == 0 else held.arm_depth_left]


## The angle between where the hand's fingers run ([param fingers], the hand frame's Y) and where the forearm does.
static func bend_deg(fingers: Vector3, forearm: Vector3) -> float:
	return rad_to_deg(fingers.angle_to(forearm))


## The least bend this shoulder and hand allow, wherever the elbow swings on its circle about the line between them.
static func best_deg(shoulder: Vector3, elbow: Vector3, wrist: Vector3, fingers: Vector3) -> float:
	var line_dir := (wrist - shoulder).normalized()
	var centre := shoulder + line_dir * (elbow - shoulder).dot(line_dir)
	var out := -fingers + line_dir * fingers.dot(line_dir)
	if out.length() < 0.0001:
		return bend_deg(fingers, wrist - elbow)
	return bend_deg(fingers, wrist - (centre + out.normalized() * (elbow - centre).length()))


static func line(worst: Dictionary) -> String:
	return "R %.0f of best %.0f (%s), L %.0f of best %.0f (%s)" % [worst.get("bend_R", -1.0), worst.get("best_R", -1.0), worst.get("bend_at_R", "-"), worst.get("bend_L", -1.0), worst.get("best_L", -1.0), worst.get("bend_at_L", "-")]


## The arm's length this frame, keeping in [param worst] the longest per side and reload phase with where the shoulder and
## the wrist sat in the eye's frame: an over-stretched arm is then read from the line alone.
static func note_arm(worst: Dictionary, skeleton: Skeleton3D, side: String, camera: Camera3D, vm: Node) -> float:
	var long := arm_length(skeleton, side)
	var seq: Variant = vm.get(&"_seq") if vm != null else null
	var phase := str((seq as Object).call(&"phase_at", float(vm.get(&"_reload_fraction")))) if seq is Object else "-"
	var by: Dictionary = worst.get_or_add("arms_by_phase", {})
	var key := side + " " + phase
	if long > float((by.get(key, [0.0]) as Array)[0]):
		var eye := camera.global_transform.affine_inverse() * skeleton.global_transform
		by[key] = [snappedf(long, 0.001),
			(eye * skeleton.get_bone_global_pose(skeleton.find_bone("UpperArm." + side)).origin).snapped(Vector3.ONE * 0.01),
			(eye * skeleton.get_bone_global_pose(skeleton.find_bone("Middle1." + side)).origin).snapped(Vector3.ONE * 0.01)]
	return long


## The arm on [param side] ("R" or "L") along its bones, shoulder to elbow to wrist, metres in the world; 0 with no such bones.
static func arm_length(skeleton: Skeleton3D, side: String) -> float:
	var up := skeleton.find_bone("UpperArm." + side)
	var low := skeleton.find_bone("LowerArm." + side)
	var wrist := skeleton.find_bone("Middle1." + side)
	if up < 0 or low < 0 or wrist < 0:
		return 0.0
	var a := skeleton.get_bone_global_pose(up).origin
	var b := skeleton.get_bone_global_pose(low).origin
	var c := skeleton.get_bone_global_pose(wrist).origin
	return (a.distance_to(b) + b.distance_to(c)) * skeleton.global_transform.basis.get_scale().x

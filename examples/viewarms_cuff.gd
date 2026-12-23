extends RefCounted
## headless_viewarms' wrist check, split out for the file size gate: every drawn glove's cuff follows its forearm
## (FcGloveCuff). Without it the cuff stood out sideways and the sleeve met the glove from below (knife idle, revolver).

const GloveCuff := preload("../game/fc_glove_cuff.gd")
## Degrees the cuff may miss the forearm by, past what GloveCuff.most leaves over.
const SLACK := 1.0


static func check(suite: Node, id: StringName) -> void:
	var held: GSPlayerViewArms = (suite._client.get("view_arms") as Node3D).get(&"arms")
	var figure := held.arms() as GSHumanoidFigure
	if figure == null:
		return
	var skeleton := figure.skeleton()
	var forearms: Array[StringName] = [&"LowerArm.R", &"LowerArm.L"]
	for i in 2:
		var hand: GSViewHand = held.hands()[i]
		if not hand.visible:
			continue
		var bones := hand.mesh_instance().get_parent() as Skeleton3D
		var cuff := bones.find_bone(GloveCuff.BONE)
		if not suite._check(cuff >= 0, "%s hip: the %s glove has a wrist joint" % [id, hand.name]):
			continue
		var frame := hand.global_transform
		var elbow := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(forearms[i])).origin
		var line := frame.basis.orthonormalized().inverse() * (frame.origin - elbow)
		var bend := rad_to_deg(Vector3.UP.angle_to(line))
		var miss := rad_to_deg((bones.get_bone_pose_rotation(cuff) * Vector3.UP).angle_to(line))
		suite._check(miss <= maxf(bend - GloveCuff.most, 0.0) + SLACK, "%s hip: the %s glove's cuff runs along the forearm" % [id, hand.name],
			"wrist bent %.0f deg, cuff off the forearm %.1f deg" % [bend, miss])

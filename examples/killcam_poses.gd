extends RefCounted
## headless_killcam's check that replayed bodies are drawn in their recorded poses, split out for the size gate.

## Bones gs-player-char's floor lift writes after a replayed blend, and how far it may turn them off it.
const LIFTED_LEG_BONES := ["UpperLeg.L", "UpperLeg.R", "LowerLeg.L", "LowerLeg.R", "Foot.L", "Foot.R"]
const LIFTED_LEG_MAX_RAD := 0.1


## Whether bone [param i] is in an arm. A row gs-player-char 160 marked (count negative) has its arms solved onto the gun, not drawn as recorded.
static func _in_arm(sk: Skeleton3D, i: int) -> bool:
	while i >= 0 and not sk.get_bone_name(i).begins_with("Shoulder") and not sk.get_bone_name(i).begins_with("UpperArm"):
		i = sk.get_bone_parent(i)
	return i >= 0


## Every other body in the final killcam wears the pose it was drawn in at the replayed moment, not its rest pose.
static func check(suite: Node, client: Node, host: Node, killer: Object, me: Object) -> void:
	# The bones are read inside the replay's frame_drawn, right after the host posed them: what that frame draws. Read at
	# the next frame's process_frame they had been through that frame's physics ticks (0-N of them, by wall time), which
	# is not what was drawn. (frame_pre_draw is not emitted headless.)
	var at := [NAN, -1]
	var mark := func(s: Dictionary) -> void:
		at[0] = s["time"]
		at[1] = Engine.get_process_frames()
	# gs-replay 12: the compared bodies are posed although the replay camera is not looking at them (cull_unseen).
	var kept: Variant = host.get(&"always_posed")
	if kept != null:
		var every := {}
		for p: Object in client.get("game").call(&"players"):
			every[p.get(&"player_id")] = true
		host.set(&"always_posed", every)
	host.killcam.frame_drawn.connect(mark)
	# Two frames: the replay's first pose culls nothing (the camera is still the game's), the second is the one compared.
	await host.killcam.frame_drawn
	await host.killcam.frame_drawn
	host.killcam.frame_drawn.disconnect(mark)
	if kept != null:
		host.set(&"always_posed", kept)
	var drawn: Dictionary = host.poses.sample(at[0]) if at[1] == Engine.get_process_frames() else {}
	var compared := 0
	var worst := 0.0
	var worst_leg := 0.0
	var off_rest := INF
	for id: Variant in (drawn.get("b", {}) as Dictionary):
		var p: Object = client.get("game").call(&"player_for", id)
		if p == null or p == killer or p == me or not (drawn["a"] as Dictionary).has(id):
			continue
		var a: PackedFloat32Array = drawn["a"][id]
		var b: PackedFloat32Array = drawn["b"][id]
		var sk: Skeleton3D = p.figure.skeleton()
		var unheld := a[0] < 0.0 or b[0] < 0.0
		for i in sk.get_bone_count():
			var k := 13 + i * 4
			var want := Quaternion(a[k], a[k + 1], a[k + 2], a[k + 3]).normalized().slerp(Quaternion(b[k], b[k + 1], b[k + 2], b[k + 3]).normalized(), drawn["alpha"])
			var off := sk.get_bone_pose_rotation(i).normalized().angle_to(want)
			# gs-player-char's pose_apply lifts a foot the blend between two rows carried under the floor (two-bone, visual
			# only, aa9b263): the leg bones are drawn off the blend on purpose (fc_swat 0.027 rad), bounded, not compared exact.
			if LIFTED_LEG_BONES.has(sk.get_bone_name(i)):
				worst_leg = maxf(worst_leg, off)
			elif not (unheld and _in_arm(sk, i)):
				worst = maxf(worst, off)
		var rest := 0.0
		for i in sk.get_bone_count():
			rest = maxf(rest, sk.get_bone_pose_rotation(i).normalized().angle_to(sk.get_bone_rest(i).basis.get_rotation_quaternion()))
		off_rest = minf(off_rest, rest)
		compared += 1
	suite._check(compared > 0 and worst < 0.02, "the final killcam draws each body in its recorded pose (%d bodies, worst %.3f rad)" % [compared, worst])
	suite._check(compared > 0 and worst_leg < LIFTED_LEG_MAX_RAD, "and its legs within the floor lift of it (worst %.3f rad, limit %.2f)" % [worst_leg, LIFTED_LEG_MAX_RAD])
	suite._check(compared > 0 and off_rest > 0.3, "and none stands in its rest pose (least %.2f rad from it)" % off_rest)

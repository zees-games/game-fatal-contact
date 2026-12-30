extends RefCounted
## headless_killcam's viewport/flash churn check, split out for the size gate.

const KillPovView := preload("../game/fc_kill_pov_view.gd")


## footage soak 63 bots: SubViewports (42 -> 51) and pooled muzzle flashes only ever rose over a match. Every viewport
## and flash node the kill view owns is bounded by its rig pool: many kills by many guns add none past the first laps.
static func check(suite: Node, view: KillPovView, cam: Camera3D, aux: PackedFloat32Array) -> void:
	var ids: Array = AwWeaponArtTable.table().keys()
	for lap in 2:
		await _lap(suite, view, cam, aux, ids)
	var base := _owned(view)
	var worst := base.duplicate()
	for lap in 3:
		await _lap(suite, view, cam, aux, ids)
		var now := _owned(view)
		for k: String in now:
			worst[k] = maxi(int(worst[k]), int(now[k]))
	suite._check(int(worst["SubViewport"]) <= int(base["SubViewport"]), "%d kills by every gun add no SubViewport to the kill view past the pool's first laps" % (3 * ids.size()), "%s -> %s" % [base, worst])
	suite._check(int(worst["GPUParticles3D"]) <= int(base["GPUParticles3D"]) and int(worst["Node"]) <= int(base["Node"]), "and no flash, particle or node either", "%s -> %s" % [base, worst])
	suite._check(int(base["SubViewport"]) <= KillPovView.rig_cap() * 4, "the viewports it holds stay within the rig pool's size", str(base))


static func _lap(suite: Node, view: KillPovView, cam: Camera3D, aux: PackedFloat32Array, ids: Array) -> void:
	for id: Variant in ids:
		var shot := aux.duplicate()
		shot[0] = float(String(id).hash() & 0xFFFFFF)
		view.present.call({"camera": cam, "aux": shot, "fov": 75.0, "behind": false})
		await suite.get_tree().process_frame
		view.present.call({})
	await suite.get_tree().process_frame


## SubViewports, particle emitters and all nodes under [param root].
static func _owned(root: Node) -> Dictionary:
	var out := {"SubViewport": 0, "GPUParticles3D": 0, "Node": 0}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		out["Node"] += 1
		if n is SubViewport:
			out["SubViewport"] += 1
		elif n is GPUParticles3D:
			out["GPUParticles3D"] += 1
		stack.append_array(n.get_children())
	return out

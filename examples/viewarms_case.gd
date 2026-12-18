extends RefCounted
## headless_viewarms' "a first-person case reads as a case" measure, split out for the file size gate.

## The real match judge saw a small dark gun-shaped piece hang right of the LMG's muzzle in every first-person frame
## (FC lane B rm11 to rm13, lmg D2, 2026-12-18): with the gun firing all the time, a spent case just out of the port was
## always on the screen, thrown up beside the barrel at 1.7 times life size, unlit brass in the shade of the gun. Measured
## here from the real client's own shot effects, thrown from the real view model's port as the rig throws it: over its
## first CASE_WATCH_S, the case is never longer on the screen than CASE_LONG_MAX of the screen's height, never above the
## muzzle on the screen (it falls away beside the receiver, not into the sight picture), and its brass glows enough to
## read in the gun's shade.
const CASE_WATCH_S := 0.35
const CASE_LONG_MAX := 0.07
const CASE_GLOW_MIN := 0.15


static func check(suite: Node, id: StringName) -> void:
	var vm: AwViewModel = suite._client.get("view_model")
	var body: Node = suite._client.get("player")
	if vm == null or body == null or not vm.ejects():
		return
	var fx: Node3D = body.get(&"weapons").shot_fx() if body.get(&"weapons") != null else null
	# A gun whose shot throws no case (a launcher: no "case" in its shot profile) has nothing to look at.
	if fx == null or not AwShotFx.FLASH.get(AwWeaponSound.class_for(id, GSWeaponOutcome.KIND_SHOT), {}).has("case"):
		return
	var s: Dictionary = await measure(suite, vm, fx, id)
	if not suite._check(not s.is_empty(), "%s case: a first-person shot throws a case drawn on the view's layer" % id):
		return
	suite._check(s.longest <= CASE_LONG_MAX and s.above <= 0.0 and s.glow >= CASE_GLOW_MIN,
		"%s case: a first-person case is small, falls away below the muzzle and glows (longest %.1f%% of the screen's height, at most %.0f%%; highest %.1f%% above the muzzle, at most 0; glow %.2f, at least %.2f)" % [id, s.longest * 100.0, CASE_LONG_MAX * 100.0, s.above * 100.0, s.glow, CASE_GLOW_MIN])


## {longest, above, glow} for one case thrown from the port, or {} when no case was drawn on the view's layer.
static func measure(suite: Node, vm: AwViewModel, fx: Node3D, id: StringName) -> Dictionary:
	var camera: Camera3D = body_camera(suite)
	var tall := float(camera.get_viewport().get_visible_rect().size.y)
	var before: Array = (fx.get(&"_shells") as Array).duplicate()
	fx.call(&"play_eject", vm.eject_transform(), id, vm.eject_speed(), vm.eject_scale())
	var shells: Array = fx.get(&"_shells")
	if shells.is_empty() or (not before.is_empty() and shells.back() == before.back()):
		return {}
	var shell: Dictionary = shells.back()
	var node := shell["node"] as MeshInstance3D
	if node == null or (node.layers & camera.cull_mask) == 0:
		return {}
	var best := {"longest": 0.0, "above": -1.0, "glow": 0.0}
	var mat := node.material_override as StandardMaterial3D
	if mat != null and mat.emission_enabled:
		best.glow = maxf(mat.emission.r, maxf(mat.emission.g, mat.emission.b)) * mat.emission_energy_multiplier  # its brightest channel: a shotgun's red hull glows red
	var tree: SceneTree = suite.get_tree()
	var start := Time.get_ticks_msec()
	while float(Time.get_ticks_msec() - start) / 1000.0 < CASE_WATCH_S:
		await tree.process_frame
		if not node.visible or not shells.has(shell):
			continue
		var ends := [node.global_transform * Vector3(0, -0.5, 0), node.global_transform * Vector3(0, 0.5, 0)]
		if camera.is_position_behind(ends[0]) or camera.is_position_behind(ends[1]):
			continue
		var a := camera.unproject_position(ends[0])
		var b := camera.unproject_position(ends[1])
		var muzzle := camera.unproject_position(vm.muzzle_transform().origin)
		best.longest = maxf(best.longest, a.distance_to(b) / tall)
		best.above = maxf(best.above, (muzzle.y - minf(a.y, b.y)) / tall)
	return best


static func body_camera(suite: Node) -> Camera3D:
	return suite._client.get("player").camera

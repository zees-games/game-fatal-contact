extends RefCounted

## The team bodies' hands hold the AK with the palm in line with the forearm, standing, running and sprinting. Their
## re-rig mapped Mixamo's Hand onto Middle1 (the middle finger's root), so the support-hand wrap, which curls Middle1,
## folded the whole palm down at the wrist: the left hand hung open under the handguard while running (FC judge,
## fc_swat D1). The skeleton measured right (the wrap on, the hand bone 0.02 m from the fore-end); only the skinned
## mesh showed it, so this skins the drawn LOD0's palm vertices on the CPU and measures the fold.
## Skipped (no checks) when res://assets/team_bodies is not fetched.

const FcPlayer := preload("../game/fc_player.gd")
const FcAvatars := preload("../game/fc_avatars.gd")
const FcTeamBodies := preload("../game/fc_team_bodies.gd")
const FigureFit := preload("headless_figure_fit.gd")

const DIR := "res://assets/team_bodies"
const BODIES: Array[String] = ["fc_swat", "fc_military"]
## The most the drawn palm may bend off the forearm (degrees). The kit's own bodies keep it rigid (0); the folded
## fc_swat palm measured 60-100 degrees.
const MAX_FOLD_DEG := 25.0
## Frames each way of moving is held before it is measured.
const SETTLE := 90
## Palm vertices: along the wrist-to-knuckle line (fraction of it) and within this of it (metres, rest pose), and
## at least half on the forearm or a finger's root bone: the knuckles and thumb bend with the fingers, the palm does not.
const PALM_T := Vector2(0.05, 1.0)
const PALM_R := 0.06
const PALM_ROOTS: Array[String] = ["LowerArm.", "Middle1.", "Index1.", "Pinky1."]
const PALM_ROOT_MIN := 0.5

var suite: GSGameCheckSuite


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run(target: FcPlayer) -> void:
	if not FileAccess.file_exists(DIR + "/fc_swat.glb") or not FcTeamBodies.has_bodies():
		print("  SKIP palm fold: %s is not fetched here" % DIR)
		return
	var ffa := FcTeamBodies._ffa
	for body in BODIES:
		var got := FcTeamBodies.register(body, DIR)
		FcTeamBodies._ffa = true
		if not suite._check(got.size() == 1 and got[0] == StringName(body), "%s registers" % body, str(got)):
			continue
		_rewear(target)
		var fig: Node3D = target.figure
		var held := target.held as AwWorldModel
		if not suite._check(fig != null and held != null and held.equip(AwWeaponArtTable.get_art(&"rifle")), "%s wears a figure holding the AK" % body):
			continue
		held.visible = true
		fig.carry.set_class(&"rifle")
		fig.set_hold(FcPlayer.HOLD_GUN)
		var mi := _lod0(fig)
		if not suite._check(mi != null, "%s draws a skinned LOD0" % body):
			continue
		for case: Array in [["standing", 0.0, false], ["running", 5.74, false], ["sprinting", 7.0, true]]:
			for i in SETTLE:
				fig.set_motion({"sprinting": case[2], "velocity": Vector3(0.0, 0.0, -float(case[1])), "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
				FcPlayer.open_figure_batch()
				target._step_figure(float(case[1]), 1.0 / 60.0)
				FcPlayer.close_figure_batch()
				await suite.get_tree().process_frame
			# The registered bodies' run knees (FC judge 2026-12-17, low tier swat and military: a splayed, bow-legged run): the hip-width spread
			# the stock avatars' "run at" holds, on the team bodies, whose clips gs-player-char squares (GSHumanoidStand.SQUARED, API 112).
			if case[1] > 0.0:
				var splay := maxf(FigureFit._splay(fig.skeleton(), ".L"), FigureFit._splay(fig.skeleton(), ".R"))
				print("  knees %s %s: splay %.2f" % [body, case[0], splay])
				suite._check(splay <= FigureFit.SPLAY_MAX, "%s %s: the knees bend over the feet, not out" % [body, case[0]], "splay %.2f of the hips' width (at most %.1f)" % [splay, FigureFit.SPLAY_MAX])
			for side in ["L", "R"]:
				var fold := _fold_deg(fig.skeleton(), mi, side)
				print("  palm %s %s %s: fold %.1f deg" % [body, case[0], side, fold])
				suite._check(fold >= 0.0 and fold <= MAX_FOLD_DEG, "%s %s: the %s palm stays in line with the forearm on the AK" % [body, case[0], "left" if side == "L" else "right"], "%.1f deg (limit %.0f; -1 = no palm vertices)" % [fold, MAX_FOLD_DEG])
	var _reset := FcTeamBodies.register("", "")
	FcTeamBodies._ffa = ffa
	_rewear(target)


func _rewear(target: FcPlayer) -> void:
	if target.body_mesh != null:
		target.remove_child(target.body_mesh)
		target.body_mesh.free()
		target.body_mesh = null
		target.figure = null
		target.held = null
	target.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(FcTeamBodies.look_key(target.player_id)))


static func _lod0(fig: Node3D) -> MeshInstance3D:
	for mi: MeshInstance3D in fig.find_children("*", "MeshInstance3D", true, false):
		if mi.skin != null and mi.mesh != null and (mi.name == "LOD0" or String(mi.name).begins_with("LOD0")):
			return mi
	return null


## Degrees between where the palm would point riding the forearm and where the skinned palm points; -1 when the mesh
## has no vertices on the palm line.
static func _fold_deg(sk: Skeleton3D, mi: MeshInstance3D, side: String) -> float:
	var arm := sk.find_bone("LowerArm." + side)
	var wb := sk.find_bone("Middle1." + side)
	var kb := sk.find_bone("Middle2." + side)
	if arm < 0 or wb < 0 or kb < 0:
		return -1.0
	var wrist := sk.get_bone_global_rest(wb).origin
	var line := sk.get_bone_global_rest(kb).origin - wrist
	var skin := mi.skin
	var bones := PackedInt32Array()
	var root := {}
	for r in PALM_ROOTS:
		root[sk.find_bone(r + side)] = true
	for i in skin.get_bind_count():
		var b := skin.get_bind_bone(i)
		bones.append(b if b >= 0 else sk.find_bone(skin.get_bind_name(i)))
	var arrays := mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bi: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var bw: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var per := bi.size() / maxi(verts.size(), 1)
	var near := [Vector3.ZERO, 0, Vector3.ZERO]
	var far := [Vector3.ZERO, 0, Vector3.ZERO]
	for v in verts.size():
		var rest := Vector3.ZERO
		var posed := Vector3.ZERO
		var on_root := 0.0
		for k in per:
			var w := bw[v * per + k]
			if w <= 0.0:
				continue
			var j := bi[v * per + k]
			var bone := bones[j]
			if root.has(bone):
				on_root += w
			rest += w * (sk.get_bone_global_rest(bone) * skin.get_bind_pose(j) * verts[v])
			posed += w * (sk.get_bone_global_pose(bone) * skin.get_bind_pose(j) * verts[v])
		var t := (rest - wrist).dot(line) / line.length_squared()
		if on_root < PALM_ROOT_MIN or t < PALM_T.x or t > PALM_T.y or (rest - (wrist + line * t)).length() > PALM_R:
			continue
		var acc: Array = near if t < 0.4 else far if t > 0.65 else []
		if acc.is_empty():
			continue
		acc[0] += posed
		acc[1] += 1
		acc[2] += rest
	if near[1] == 0 or far[1] == 0:
		return -1.0
	# the same vertices carried rigidly by the forearm: rest centroids, not the bone line, which the selection's
	# centroids do not lie along
	var palm: Vector3 = far[0] / far[1] - near[0] / near[1]
	var rest_palm: Vector3 = far[2] / far[1] - near[2] / near[1]
	var rigid := sk.get_bone_global_pose(arm).basis * (sk.get_bone_global_rest(arm).basis.inverse() * rest_palm)
	return rad_to_deg(palm.angle_to(rigid))

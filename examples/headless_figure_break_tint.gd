extends RefCounted

## A team body's limb broken off by a critical keeps the side dye of the body it came from. The team shader dyes by vertex
## colour (how far, the side marker); the baked piece had no vertex colours and took surface 0's material, so it lay on
## the floor dyed whole in the side's navy beside a camo corpse (FC judge, fc-avatar-footage-parts-1, fc_swat D1).
## Each team body is worn in a team side's colour and both arms and both legs are baked off the skin as a critical does
## (gs-player-char's GSPlayerBodyBreak.bake_bones); every piece surface must carry its source surface's vertex colours
## and the body's material. Skipped (no checks) when res://assets/team_bodies is not fetched.

const FcPlayer := preload("../game/fc_player.gd")
const FcAvatars := preload("../game/fc_avatars.gd")
const FcTeamBodies := preload("../game/fc_team_bodies.gd")
const FcNewerApi := preload("../game/fc_newer_api.gd")
const RagdollState := preload("res://addons/gs_player_char/nodes/gs_player_ragdoll_state.gd")

const DIR := "res://assets/team_bodies"
const BODIES: Array[String] = ["fc_swat", "fc_military"]
const BODY_BREAK := "res://addons/gs_player_char/nodes/gs_player_body_break.gd"
const SIDE := Color(0.15, 0.25, 0.75)
const TINT := 0.32

var suite: GSGameCheckSuite


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run(target: FcPlayer) -> void:
	if not FileAccess.file_exists(DIR + "/fc_swat.glb") or not FcTeamBodies.has_bodies():
		print("  SKIP break tint: %s is not fetched here" % DIR)
		return
	var broke: GDScript = load(BODY_BREAK)
	var keep := [FcTeamBodies._ffa, FcTeamBodies._sides, FcTeamBodies._tint, FcTeamBodies.forced]
	for body in BODIES:
		var got := FcTeamBodies.register(body, DIR)
		if not suite._check(got.size() == 1 and got[0] == StringName(body), "%s registers" % body, str(got)):
			continue
		FcTeamBodies.forced = true
		FcTeamBodies._ffa = false
		FcTeamBodies._tint = TINT
		FcTeamBodies._sides = {target.team: [StringName(body), SIDE]}
		FcNewerApi.script_of(&"GSHumanoidAssets").set(&"team_tint", TINT)
		_rewear(target)
		await suite.get_tree().process_frame
		var skinned: Array = GSRagdollScan.skinned_meshes(target.body_mesh)  # perf-lint: allow untyped_array test
		if not suite._check(not skinned.is_empty(), "%s draws skinned meshes" % body):
			continue
		var skeleton := (skinned[0] as MeshInstance3D).get_node((skinned[0] as MeshInstance3D).skeleton) as Skeleton3D
		var pieces := 0
		var bad: PackedStringArray = []
		for role: int in [RagdollState.Role.ARM_L, RagdollState.Role.ARM_R, RagdollState.Role.LEG_L, RagdollState.Role.LEG_R]:
			var bones: PackedInt32Array = broke.call(&"bones_of_role", skeleton, role)
			for mesh: MeshInstance3D in skinned:
				var piece: MeshInstance3D = broke.call(&"bake_bones", mesh, skeleton, bones)
				if piece == null:
					continue
				pieces += 1
				var why := _differs(mesh, piece)
				if why != "":
					bad.append("%s role %d: %s" % [mesh.name, role, why])
				piece.free()
		print("  break tint %s: %d pieces from %d skinned meshes" % [body, pieces, skinned.size()])
		suite._check(pieces >= 4, "%s: a critical bakes its arms and legs off the skin" % body, "%d pieces" % pieces)
		suite._check(bad.is_empty(), "%s: a broken-off limb keeps its body's dye (vertex colours and material per surface)" % body, "; ".join(bad))
	var _reset := FcTeamBodies.register("", "")
	FcTeamBodies._ffa = keep[0]
	FcTeamBodies._sides = keep[1]
	FcTeamBodies._tint = keep[2]
	FcTeamBodies.forced = keep[3]
	_rewear(target)


## Why [param piece] is drawn unlike [param mesh] ("" when it is not): a surface without the source's vertex colours, or another material.
static func _differs(mesh: MeshInstance3D, piece: MeshInstance3D) -> String:
	var source_coloured := false
	for s in mesh.mesh.get_surface_count():
		if mesh.mesh.surface_get_format(s) & Mesh.ARRAY_FORMAT_COLOR:
			source_coloured = true
	var baked := piece.mesh
	for s in baked.get_surface_count():
		if source_coloured and not (baked.surface_get_format(s) & Mesh.ARRAY_FORMAT_COLOR):
			return "surface %d lost its vertex colours" % s
		var drawn := piece.material_override if piece.material_override != null else baked.surface_get_material(s)
		if mesh.material_override != null and drawn != mesh.material_override:
			return "surface %d is not drawn with the body's material" % s
		if drawn == null:
			return "surface %d has no material" % s
	return ""


func _rewear(target: FcPlayer) -> void:
	if target.body_mesh != null:
		target.remove_child(target.body_mesh)
		target.body_mesh.free()
		target.body_mesh = null
		target.figure = null
		target.held = null
	target.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(FcTeamBodies.look_key(target.player_id)))

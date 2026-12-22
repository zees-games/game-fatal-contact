extends RefCounted
## Bends each first-person glove at the wrist, so its cuff stays on the sleeve. The addon's glove ([GSViewHand]) has finger joints only: its
## cuff is one piece with the palm, so whenever the grip turned the hand from the forearm (30 to 60 degrees on every gun) the cuff stuck out
## empty and the sleeve ran into the back of the hand (owner's footage 2026-12-20 and 12-21). This adds the missing wrist joint to the built
## hand: a Cuff bone at the wrist, the glove below the heel of the hand weighted to it, turned each frame to the forearm.

const GloveSkin := preload("fc_glove_skin.gd")
const BONE := "Cuff"
## Where the glove bends (metres along the hand from the wrist, + toward the fingers): all palm above the first, all cuff below the second.
const BEND_FROM := 0.018
const BEND_TO := -0.03
## The most the cuff turns from the palm, degrees: a real wrist's limit, past which the glove would fold through itself.
static var most := 80.0
## The cuff's girth and length against the glove's own: wide enough to go over the sleeve's end, which narrows to the wrist.
static var girth := 1.12
static var length := 1.25

## The weighted meshes, by the glove mesh they came from (held as the key, so it is not freed under us): a second rig shares them.
static var _meshes: Dictionary[Mesh, ArrayMesh] = {}


## Turns the cuffs of [param rig]'s drawn hands to their forearms; call after its tick.
static func follow(rig: GSPlayerViewArms) -> void:
	var figure := rig.arms() as GSHumanoidFigure
	if figure == null:
		return
	var skeleton := figure.skeleton()
	var hands := rig.hands()
	if skeleton == null or hands.size() < 2:
		return
	_turn(skeleton, hands[0], &"LowerArm.R")
	_turn(skeleton, hands[1], &"LowerArm.L")


static func _turn(skeleton: Skeleton3D, hand: GSViewHand, forearm: StringName) -> void:
	if not hand.visible or hand.mesh_instance() == null:
		return
	var elbow := skeleton.find_bone(forearm)
	var bones := hand.mesh_instance().get_parent() as Skeleton3D
	if elbow < 0 or bones == null:
		return
	var cuff := bones.find_bone(BONE)
	if cuff < 0:
		cuff = _fit(hand.mesh_instance(), bones)
		if cuff < 0:
			return
	var frame := hand.global_transform
	var line := frame.basis.orthonormalized().inverse() * (frame.origin - skeleton.global_transform * skeleton.get_bone_global_pose(elbow).origin)
	var turn := cuff_turn(line, most)
	if not turn.is_equal_approx(bones.get_bone_pose_rotation(cuff)):
		bones.set_bone_pose_rotation(cuff, turn)


## The cuff's turn in the hand's frame for a forearm running along [param line] (elbow to wrist), by [param limit] degrees at most.
static func cuff_turn(line: Vector3, limit: float) -> Quaternion:
	var axis := Vector3.UP.cross(line)
	if axis.length() < 0.0001:
		return Quaternion.IDENTITY
	return Quaternion(axis.normalized(), minf(Vector3.UP.angle_to(line), deg_to_rad(limit)))


## Adds the wrist joint to a built hand: the bone, its bind and the mesh weighted to it. The bone's index, or -1 for a mesh it cannot weigh.
static func _fit(drawn: MeshInstance3D, bones: Skeleton3D) -> int:
	if drawn.skin == null or drawn.mesh == null or drawn.mesh.get_surface_count() != 1:
		return -1
	var cuff := bones.get_bone_count()
	var mesh: ArrayMesh = _meshes.get(drawn.mesh)
	if mesh == null:
		mesh = _weighted(drawn.mesh, bones, cuff)
		_meshes[drawn.mesh] = mesh
	bones.add_bone(BONE)
	bones.set_bone_parent(cuff, 0)
	bones.set_bone_pose_scale(cuff, Vector3(girth, length, girth))
	var skin := drawn.skin.duplicate() as Skin
	skin.add_named_bind(BONE, Transform3D.IDENTITY)
	drawn.skin = skin
	drawn.mesh = mesh
	return cuff


## [param source] with its finger roots repaired and the wrist bone's share of each vertex below [constant BEND_FROM] moved to bone [param cuff].
static func _weighted(source: Mesh, skeleton: Skeleton3D, cuff: int) -> ArrayMesh:
	var arrays := source.surface_get_arrays(0)
	GloveSkin.repair(arrays, skeleton)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	for v in verts.size():
		var share := cuff_share(verts[v].y)
		if share <= 0.0:
			continue
		var palm := -1
		var free := -1
		for slot in range(v * 4, v * 4 + 4):
			if weights[slot] <= 0.0:
				free = slot
			elif bones[slot] == 0:
				palm = slot
		if palm < 0 or free < 0:
			continue
		bones[free] = cuff
		weights[free] = weights[palm] * share
		weights[palm] *= 1.0 - share
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, GSViewArmsMaterial.REST_FORMAT)
	return out


## How much of a vertex [param y] metres along the hand turns with the cuff (0 to 1).
static func cuff_share(y: float) -> float:
	return smoothstep(BEND_FROM, BEND_TO, y)

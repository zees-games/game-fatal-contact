extends RefCounted
## Gives a team body's rigid finger its joints. The fc-player-classes bodies skin the ring finger (and at distance every finger) to the
## palm's bone, `Middle1`, so it stuck out straight from every closed hand. Its vertices past the knuckle go to the middle finger's
## two joints, once per loaded body; a body skinned right has no such vertex and is left as it is.

const FcNewerApi := preload("fc_newer_api.gd")
## How far to each side of a joint the skin blends, as a share of the palm bone's length.
const BLEND := 0.12
## The least weight worth moving.
const MIN_WEIGHT := 0.02

## The loaded scene each body was last mended in, by instance id: a body loaded afresh is mended afresh.
static var _mended: Dictionary[StringName, int] = {}


## Mends the registered body [param id]; returns how many vertices moved. Cheap after the first call.
static func mend(id: StringName) -> int:
	var registered: Variant = FcNewerApi.script_of(&"GSHumanoidLook").get(&"registered")
	if not registered is Dictionary or not (registered as Dictionary).has(id):
		return 0
	var packed: PackedScene = GSHumanoidAssets.scene(GSHumanoidAssets.body_path(id))
	if packed == null or _mended.get(id, 0) == packed.get_instance_id():
		return 0
	_mended[id] = packed.get_instance_id()
	var moved := 0
	# An instance shares its meshes with the cached scene, so every figure built from it draws the mended ones.
	var model := packed.instantiate()
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		moved += mend_mesh(part.mesh as ArrayMesh, part.skin, part.get_node_or_null(part.skeleton) as Skeleton3D)
	model.free()
	return moved


## Mends one mesh. [param skeleton] names the bones of a skin bound by index, as a body read at run time is.
static func mend_mesh(mesh: ArrayMesh, skin: Skin, skeleton: Skeleton3D) -> int:
	if mesh == null or skin == null or mesh.get_blend_shape_count() > 0:
		return 0
	var chains: Array[PackedInt32Array] = []
	for side: String in [".L", ".R"]:
		var chain := PackedInt32Array()
		for joint: String in ["Middle1", "Middle2", "Middle3"]:
			chain.append(_bind_of(skin, skeleton, joint + side))
		if not chain.has(-1):
			chains.append(chain)
	var moved := 0
	var surfaces: Array[Array] = []
	var materials: Array[Material] = []
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		for chain in chains:
			moved += _reskin(arrays, skin, chain)
		surfaces.append(arrays)
		materials.append(mesh.surface_get_material(s))
	if moved == 0:
		return 0
	var flags := mesh.surface_get_format(0) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
	mesh.clear_surfaces()
	for s in surfaces.size():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surfaces[s], [], {}, flags)
		mesh.surface_set_material(s, materials[s])
	return moved


static func _bind_of(skin: Skin, skeleton: Skeleton3D, bone: String) -> int:
	for i in skin.get_bind_count():
		var bound := String(skin.get_bind_name(i))
		if bound == "" and skeleton != null and skin.get_bind_bone(i) >= 0:
			bound = skeleton.get_bone_name(skin.get_bind_bone(i))
		if bound.replace("_", ".") == bone:
			return i
	return -1


## Hands the palm bone's share of each vertex past the knuckle to the joints it lies beyond, along the finger.
static func _reskin(arrays: Array, skin: Skin, chain: PackedInt32Array) -> int:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	if points.is_empty() or bones.is_empty():
		return 0
	var per := bones.size() / points.size()
	var root := skin.get_bind_pose(chain[0]).affine_inverse().origin
	var knuckle := skin.get_bind_pose(chain[1]).affine_inverse().origin - root
	var axis := knuckle.normalized()
	var first := knuckle.length()
	var second := (skin.get_bind_pose(chain[2]).affine_inverse().origin - root).dot(axis)
	var blend := first * BLEND
	var moved := 0
	for at in bones.size():
		if bones[at] != chain[0] or weights[at] < MIN_WEIGHT:
			continue
		var v := at / per
		var along := (points[v] - root).dot(axis)
		var past := smoothstep(first - blend, first + blend, along)
		if past <= 0.0:
			continue
		var share := weights[at]
		var tip := smoothstep(second - blend, second + blend, along) * past
		weights[at] = share * (1.0 - past)
		_give(bones, weights, v * per, per, chain[1], share * (past - tip))
		_give(bones, weights, v * per, per, chain[2], share * tip)
		_whole(weights, v * per, per)
		moved += 1
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	return moved


## Adds [param share] of [param bone] to one vertex: its own slot, or the lightest when that is lighter.
static func _give(bones: PackedInt32Array, weights: PackedFloat32Array, from: int, per: int, bone: int, share: float) -> void:
	if share <= 0.0:
		return
	var least := from
	for i in range(from, from + per):
		if bones[i] == bone and weights[i] > 0.0:
			weights[i] += share
			return
		if weights[i] < weights[least]:
			least = i
	if weights[least] < share:
		bones[least] = bone
		weights[least] = share


static func _whole(weights: PackedFloat32Array, from: int, per: int) -> void:
	var total := 0.0
	for i in range(from, from + per):
		total += weights[i]
	for i in range(from, from + per):
		weights[i] /= maxf(total, 0.0001)

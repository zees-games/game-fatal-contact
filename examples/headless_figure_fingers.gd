extends RefCounted
## A team body's ring finger, skinned whole to the palm's bone, is given the middle finger's joints (game/fc_body_fingers.gd): measured on a
## bare finger, since the bodies themselves are an optional download no suite box has.

const BodyFingers := preload("../game/fc_body_fingers.gd")
## Where the finger's three joints sit along it, and how far it reaches (metres), as on `fc_military`.
const JOINTS: Array[float] = [0.0, 0.054, 0.08]
const REACH := 0.104
const STEPS := 26
## The most a fingertip may still hang from the palm bone.
const MAX_RIGID := 0.01

var suite: GSGameCheckSuite


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run() -> void:
	var skeleton := _skeleton()
	var skin := _skin()
	var mesh := _finger()
	var moved := BodyFingers.mend_mesh(mesh, skin, skeleton)
	skeleton.free()
	var past := 0.0
	var palm := 1.0
	var sums := 0.0
	var arrays := mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for v in points.size():
		var rigid := _weight(arrays, v, 0)
		if points[v].y > JOINTS[1] * 1.15:
			past = maxf(past, rigid)
		elif points[v].y < JOINTS[1] * 0.85:
			palm = minf(palm, rigid)
		sums = maxf(sums, absf(1.0 - rigid - _weight(arrays, v, 1) - _weight(arrays, v, 2)))
	var tip := _weight(arrays, points.size() - 1, 2)
	suite._check(moved > 0 and past <= MAX_RIGID and tip >= 1.0 - MAX_RIGID, "a finger skinned to the palm bends at its joints (%d moved, %.2f left on the palm past the knuckle, tip %.2f on the last joint)" % [moved, past, tip])
	suite._check(palm >= 1.0 - MAX_RIGID and sums <= MAX_RIGID, "the palm keeps its bone and every vertex its whole weight (palm %.2f, off by %.3f)" % [palm, sums])
	suite._check(mesh.surface_get_material(0) != null and mesh.get_surface_count() == 1, "the mended mesh keeps its surface and material")


func _weight(arrays: Array, v: int, bone: int) -> float:
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var sum := 0.0
	for i in range(v * 4, v * 4 + 4):
		if bones[i] == bone:
			sum += weights[i]
	return sum


func _skeleton() -> Skeleton3D:
	var skeleton := Skeleton3D.new()
	for side: String in [".L", ".R"]:
		for i in JOINTS.size():
			var _bone := skeleton.add_bone("Middle%d%s" % [i + 1, side])
	return skeleton


## Bound by bone index, as a body's glb read at run time is.
func _skin() -> Skin:
	var skin := Skin.new()
	for bone in JOINTS.size() * 2:
		# The right hand's joints are far off, so only the left's own vertices move.
		var at := Vector3(0.0 if bone < JOINTS.size() else 5.0, JOINTS[bone % JOINTS.size()], 0.0)
		skin.add_bind(bone, Transform3D(Basis(), at).affine_inverse())
	return skin


func _finger() -> ArrayMesh:
	var points := PackedVector3Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	for i in STEPS + 1:
		for x: float in [-0.008, 0.008, 0.0]:
			points.append(Vector3(x, REACH * i / STEPS, 0.0))
			bones.append_array([0, 0, 0, 0])
			weights.append_array([1.0, 0.0, 0.0, 0.0])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, StandardMaterial3D.new())
	return mesh

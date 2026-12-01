@tool
## The remote bodies' turns batched into one gs-sim call per frame (cl_native_r_pose): the queue that
## [method _pose_body] fills and the apply the render batch runs before guns and tags.
extends "fc_nameplate_view.gd"

## The body turns queued for this frame's one pose call ([method _apply_queued_poses]): the mesh, two angles each
## (the summed yaw and the roll, degrees), and with parity on the script's code and basis.
static var _q_pose_meshes: Array[Node3D] = []
static var _q_pose_angles := PackedFloat64Array()
static var _q_pose_expect := PackedInt32Array()
static var _q_pose_bases: Array[Basis] = []
static var _q_pose_n := 0

## Queues this body's turn ([param turn] and [param roll] degrees) for this frame's one pose call. With parity on, also
## the script's answer: whether it would skip, and the basis it would write.
func _queue_pose(turn: float, roll: float) -> void:
	var i := _q_pose_n
	_q_pose_n += 1
	if _q_pose_meshes.size() < _q_pose_n:
		_q_pose_meshes.resize(_q_pose_n)
		_q_pose_angles.resize(_q_pose_n * 2)
		_q_pose_expect.resize(_q_pose_n)
		_q_pose_bases.resize(_q_pose_n)
	_q_pose_meshes[i] = body_mesh
	_q_pose_angles[i * 2] = turn
	_q_pose_angles[i * 2 + 1] = roll
	if render_parity:
		var posed := Basis(Vector3.UP, deg_to_rad(turn)) * Basis(Vector3.BACK, deg_to_rad(roll))
		_q_pose_bases[i] = posed
		_q_pose_expect[i] = 0 if pose_skip_enabled and body_mesh.global_basis.is_equal_approx(posed) else 1

## Turns every queued body mesh in one gs-sim call, before the frame's guns and tags. With parity on, compares each
## to the script's answer. A wrong-sized answer (an error the extension already printed) turns them in script.
static func _apply_queued_poses() -> void:
	var n := _q_pose_n
	if n == 0:
		return
	_q_pose_n = 0
	if _q_pose_meshes.size() != n:
		_q_pose_meshes.resize(n)
		_q_pose_angles.resize(n * 2)
		_q_pose_expect.resize(n)
		_q_pose_bases.resize(n)
	var codes: PackedInt32Array = _render.pose(_q_pose_meshes, _q_pose_angles, pose_skip_enabled)
	if codes.size() != n:
		for i in n:
			var mesh := _q_pose_meshes[i]
			if is_instance_valid(mesh):
				var posed := (Basis(Vector3.UP, deg_to_rad(_q_pose_angles[i * 2]))
					* Basis(Vector3.BACK, deg_to_rad(_q_pose_angles[i * 2 + 1])))
				if not (pose_skip_enabled and mesh.global_basis.is_equal_approx(posed)):
					mesh.global_basis = posed
	elif render_parity:
		var written: PackedFloat32Array = _render.written_bases()
		var w := 0
		for i in n:
			var code := codes[i]
			var same := code == _q_pose_expect[i]
			if code == 1:
				# Nine floats: the rows; a Basis is built from its columns.
				var got := Basis(
					Vector3(written[w], written[w + 3], written[w + 6]),
					Vector3(written[w + 1], written[w + 4], written[w + 7]),
					Vector3(written[w + 2], written[w + 5], written[w + 8]))
				same = same and got == _q_pose_bases[i]
				w += 9
			if not _parity_count(&"r_pose", same):
				GSLog.warn(RENDER_PARITY_CHANNEL, "render parity r_pose", {"mesh": str(_q_pose_meshes[i].get_path()), "code": code, "script": _q_pose_expect[i]})  # perf-lint: allow all a render parity mismatch only
	# Freed bodies must not be kept alive (or read) by a queue slot.
	for i in n:
		_q_pose_meshes[i] = null

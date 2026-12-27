@tool
## The remote bodies' turns batched into one gs-sim call per frame: the queue that [method _pose_body] fills and the apply the
## render batch runs before guns and tags.
extends "fc_player_crowd.gd"

## The body turns queued for this frame's one pose call ([method _apply_queued_poses]): the mesh, and two angles each
## (the summed yaw and the roll, degrees).
static var _q_pose_meshes: Array[Node3D] = []
static var _q_pose_angles := PackedFloat64Array()
static var _q_pose_n := 0

## Queues this body's turn ([param turn] and [param roll] degrees) for this frame's one pose call.
func _queue_pose(turn: float, roll: float) -> void:
	var i := _q_pose_n
	_q_pose_n += 1
	if _q_pose_meshes.size() < _q_pose_n:
		_q_pose_meshes.resize(_q_pose_n)
		_q_pose_angles.resize(_q_pose_n * 2)
	_q_pose_meshes[i] = body_mesh
	_q_pose_angles[i * 2] = turn
	_q_pose_angles[i * 2 + 1] = roll

## Turns every queued body mesh in one gs-sim call, before the frame's guns and tags.
static func _apply_queued_poses() -> void:
	var n := _q_pose_n
	if n == 0:
		return
	_q_pose_n = 0
	if _q_pose_meshes.size() != n:
		_q_pose_meshes.resize(n)
		_q_pose_angles.resize(n * 2)
	_render.pose(_q_pose_meshes, _q_pose_angles, pose_skip_enabled)
	# Freed bodies must not be kept alive (or read) by a queue slot.
	_q_pose_meshes.fill(null)

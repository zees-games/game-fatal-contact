extends "res://addons/gs_player_char/nodes/gs_humanoid_arm_pose.gd"
## A body's arms with nothing in the left hand: its fingers hang half curled, as a hand at rest does. The shared pose closes both hands by one
## share, so the hand beside a held grenade was as open as the grenade is wide, and flat with the fingers spread on a body holding nothing.

## How far the empty left hand closes, of a whole fist.
const FREE_HAND := 0.6
var free_hand := FREE_HAND
var _free := PackedInt32Array()
var _free_of := 0


func close_hands(skeleton: Skeleton3D, model: Node, anim: AnimationPlayer) -> void:
	super(skeleton, model, anim)
	if fist >= free_hand or skeleton == null or model == null or anim == null:
		return
	if skeleton.get_instance_id() != _fist_skeleton:
		_fist_skeleton = skeleton.get_instance_id()
		_measure_fist(skeleton, model, anim)
	if _free_of != _fist_skeleton:
		_free_of = _fist_skeleton
		_free.clear()
		for i in _fist_bones.size():
			if skeleton.get_bone_name(_fist_bones[i]).ends_with(".L"):
				var _full := _free.append(i)
	# The shared pose has closed them by [member fist] already: the rest of the way.
	var share := (free_hand - fist) / (1.0 - fist)
	for i in _free:
		var bone := _fist_bones[i]
		skeleton.set_bone_pose_rotation(bone, skeleton.get_bone_pose_rotation(bone).slerp(_fist_pose[i], share))

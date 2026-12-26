extends "res://addons/gs_player_char/nodes/gs_humanoid_arm_pose.gd"
## A body's arms with nothing in the left hand: its fingers hang half curled, as a hand at rest does. The shared pose closes both hands by one
## share, so the hand beside a held grenade was as open as the grenade is wide, and flat with the fingers spread on a body holding nothing.

## How far the empty left hand closes, of a whole fist.
const FREE_HAND := 0.6
var free_hand := FREE_HAND
## The body these arms are on. While it plays a strike overlay the raised arms give way, or the pose drawn over the clip pins the hand
## and a blade is swung by 0.11 m.
var body: GSHumanoidFigure = null
## How far the raised arms have given way, 0 to 1.
var strike := 0.0
const STRIKE_IN_SECONDS := 0.08
const STRIKE_OUT_SECONDS := 0.2
var _free := PackedInt32Array()
var _free_of := 0


## Holds a blade or grenade up in front of [param figure], until it plays a strike.
func hold_up(figure: GSHumanoidFigure) -> void:
	set(&"ready_pose", true)  # older gs_player_char releases have no such property
	body = figure


# hot-script: per frame, but an override of gs_player_char's GDScript arm pose and one move_toward; a native call costs more
func step(delta: float, running: bool, speed: float, stride: float) -> void:
	super(delta, running, speed, stride)
	if body == null or not is_finite(delta) or delta <= 0.0:
		return
	var striking := body.overlay in GSHumanoidFigure.STRIKE_CLIPS
	strike = move_toward(strike, 1.0 if striking else 0.0, delta / (STRIKE_IN_SECONDS if striking else STRIKE_OUT_SECONDS))


func apply(skeleton: Skeleton3D, model: Node, animation: Animation, to_figure: Transform3D) -> void:
	var raised := ready
	ready = raised * (1.0 - strike)
	super(skeleton, model, animation, to_figure)
	ready = raised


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

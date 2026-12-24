@tool
extends "fc_player_render_state.gd"

## A settled remote body's clip rows: gs-sim keeps the stride, the moves, the last shot and the motion numbers its
## figure reads from frame to frame, and hands the script only the clips that step and what changed about them.

## What the armed bodies' clips do this frame, five per body: its index in the crowd, the ground speed, the step, the
## CLIP_* bits and the aim in radians.
static var _row_clips := PackedFloat64Array()
const CLIP_WIDTH := 5
const CLIP_AIM := 1
const CLIP_SPRINT := 2
const CLIP_SPRINTING := 4
const CLIP_SWING := 8
const CLIP_MOVE_SHIFT := 4
const CLIP_MOVES: Array[StringName] = [&"", &"dash", &"launch", &"wall_jump"]
static var _clip_nums := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
## The figure methods a step no longer calls every frame: a figure whose script replaces one keeps the script's step.
const CLIP_HOOKS: PackedStringArray = ["set_motion", "aim", "set_hold"]
## True while gs-sim keeps this body's clip rows.
var _clip_armed := false
## The figure [member _clip_plain] was asked of (its id), so the answer is worked out once per figure.
var _clip_figure := 0
var _clip_plain := false
## Whether the loaded gs-sim keeps clip rows: -1 until asked.
static var _clips_there := -1


# hot-script: one cached flag
static func _clips_native() -> bool:
	if _clips_there < 0:
		_clips_there = 1 if ClassDB.class_has_method(&"GSSimRemoteRender", &"crowd_clip_arm") else 0
	return _clips_there == 1


## Hands this row-armed body's clip state to gs-sim, when its next steps need nothing of the script but the figure's own.
# hot-script: only for a presented body gs-sim does not hold yet; hands its state over once
func _clip_arm() -> void:
	if _clip_armed or not _clips_native() or figure == null or not body_mesh.visible or _figure_frozen:
		return
	if _figure_hold_wait or _figure_hold_kind < 0 or _figure_hold_id != mirror_weapon or _figure_throws:
		return
	if windup >= 0.0 or _windup_was >= 0.0 or (weapons != null and weapons.view_model() != null):
		return
	# The figure reads this dictionary itself from its first step on; gs-sim writes the changed keys into it.
	if not is_same(figure._motion, _figure_motion) or not _clip_figure_plain():
		return
	_figure_motion["alive"] = true
	_figure_motion["wall"] = Plane()
	_figure_motion["wall_running"] = false
	var nums := _clip_nums
	nums[0] = float(_figure_fire_seq)
	nums[1] = float(mirror_fire_seq)
	nums[2] = 1.0 if _figure_hold_kind == HOLD_MELEE else 0.0
	nums[3] = _stride_from.x
	nums[4] = _stride_from.z
	nums[5] = 1.0 if _stride_seeded else 0.0
	nums[6] = _stride_scale
	nums[7] = _move_dash
	nums[8] = _move_launch
	nums[9] = float(_move_walls)
	nums[10] = float(swim.mode_id) if swim != null else -1.0
	nums[11] = float(ladder.mode_id) if ladder != null else -1.0
	nums[12] = 1.0 if _figure_motion.has("sprinting") and _figure_motion["sprinting"] else 0.0
	nums[13] = 1.0 if figure.sprinting else 0.0
	_clip_armed = _render.crowd_clip_arm(get_instance_id(), _figure_motion, nums)


# hot-script: asks the figure's script for overrides once per figure
func _clip_figure_plain() -> bool:
	var id := figure.get_instance_id()
	if _clip_figure != id:
		_clip_figure = id
		_clip_plain = not GSHumanoidNativeSupport.overridden(figure, CLIP_HOOKS, "remote clip rows")
	return _clip_plain


## The script steps this body again, from where gs-sim left it.
# hot-script: runs when a body leaves the rows, not each frame
func _clip_take_back() -> void:
	_clip_armed = false
	var s: PackedFloat64Array = _render.crowd_clip_drop(get_instance_id())
	if s.size() != 11:
		return
	_figure_fire_seq = int(s[0])
	_stride_from = Vector3(s[1], 0.0, s[2])
	_stride_seeded = s[3] != 0.0
	_stride_scale = s[4]
	_move_dash = s[5]
	_move_launch = s[6]
	_move_walls = int(s[7])
	if not is_nan(s[8]):
		_stride_v = Vector3(s[8], s[9], s[10])


## One clip gs-sim worked out: the figure is told what changed, then steps.
# hot-script: calls the figure node with only what gs-sim says changed
func _clip_step(speed: float, delta: float, events: int, aim: float) -> void:
	_stride_frame = Engine.get_process_frames()
	if events != 0:
		var move := (events >> CLIP_MOVE_SHIFT) & 3
		if move != 0:
			_figure_move(CLIP_MOVES[move])
		if (events & CLIP_SPRINT) != 0:
			figure.sprinting = (events & CLIP_SPRINTING) != 0
		if (events & CLIP_AIM) != 0:
			figure.aim(aim)
		if (events & CLIP_SWING) != 0:
			_strike_figure()
	_step_figure(speed, delta)

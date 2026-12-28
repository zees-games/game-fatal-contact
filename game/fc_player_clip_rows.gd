@tool
extends "fc_player_render_state.gd"

## A settled remote body's clip rows: gs-sim keeps the stride, the moves, the last shot and the motion numbers its
## figure reads from frame to frame, and hands the script only the clips that step and what changed about them.

## The figure methods a step no longer calls every frame: a figure whose script replaces one keeps the script's step.
const CLIP_HOOKS: PackedStringArray = ["set_motion", "aim", "set_hold"]
## True while gs-sim keeps this body's clip rows.
var _clip_armed := false
## The figure [member _clip_plain] was asked of (its id), so the answer is worked out once per figure.
var _clip_figure := 0
var _clip_plain := false

# hot-script: asks the figure's script for overrides once per figure
func _clip_figure_plain() -> bool:
	var id := figure.get_instance_id()
	if _clip_figure != id:
		_clip_figure = id
		# Matched by the class's name: naming the class here would be a cyclic reference.
		var base: Script = figure.get_script()
		while base != null and base.get_global_name() != &"GSHumanoidFigure":
			base = base.get_base_script()
		_clip_plain = base == null or not GSNativeHooks.overridden(figure, base, CLIP_HOOKS, "remote clip rows")
	return _clip_plain


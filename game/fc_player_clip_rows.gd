@tool
extends "fc_player_render_state.gd"

## A settled remote body's clip rows: gs-sim keeps the stride, the moves, the last shot and the motion numbers its
## figure reads from frame to frame, and hands the script only the clips that step and what changed about them.

## True while gs-sim keeps this body's clip rows.
var _clip_armed := false
## The figure [member _clip_plain] was asked of (its id), so the answer is worked out once per figure.
var _clip_figure := 0
var _clip_plain := false

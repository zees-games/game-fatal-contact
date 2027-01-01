@tool
extends "fc_player_clip_rows.gd"

## What gs-sim keeps of a body between frames, forgotten when it is freed and taken back when its script presents it.

func _notification(what: int) -> void:
	# The native gate keeps a body's counters until told: a freed body is forgotten there.
	if what == NOTIFICATION_PREDELETE and _gate_native and _render != null:
		_render.forget(get_instance_id())


# native-twin: GSSimRemoteRender.crowd_drop
# hot-script: hook asked by gs-sim only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func _row_drop() -> void:
	_row_armed = false
	if _render == null:
		return
	if _clip_armed:
		_render.crowd_clip_take_back(self)
	var min_dt: float = _render.crowd_drop(get_instance_id())
	if not is_nan(min_dt):
		_anim_min_dt = min_dt

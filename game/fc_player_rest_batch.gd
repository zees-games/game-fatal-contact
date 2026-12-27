@tool
extends "fc_player_clip_rows.gd"

## The rest of every remote body's present, queued for one gs-sim call a frame (fc_player.gd opens and closes the batch).

## Remote bodies whose rest of [method present] waits for [method close_render_batch], written by index and kept sized.
static var _q_rest: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain VarArray by reference
static var _q_rest_drawn: Array = []  # perf-lint: allow untyped_array the same shape
static var _q_rest_delta := PackedFloat64Array()
static var _q_rest_n := 0
## The anim gate's rules, which every body shares.
static var _q_gate_rules := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0])


## The anim gate's rules as they are now, for `crowd_play` and `crowd_step`.
static func _write_gate_rules() -> void:
	_q_gate_rules[0] = 1.0 if anim_gate_enabled else 0.0
	_q_gate_rules[1] = float(anim_gate_every)
	_q_gate_rules[2] = still_anim_hz
	_q_gate_rules[3] = STILL_AFTER_SEC
	_q_gate_rules[4] = STILL_SPEED2


func _defer_rest(delta: float, drawn: GSFpsState) -> void:
	var i := _q_rest_n
	_q_rest_n += 1
	if _q_rest.size() < _q_rest_n:
		_q_rest.resize(_q_rest_n)
		_q_rest_drawn.resize(_q_rest_n)
		_q_rest_delta.resize(_q_rest_n)
	_q_rest[i] = self
	_q_rest_drawn[i] = drawn
	_q_rest_delta[i] = delta


func _notification(what: int) -> void:
	# The native gate keeps a body's counters until told: a freed body is forgotten there.
	if what == NOTIFICATION_PREDELETE and _gate_native and _render != null:
		_render.forget(get_instance_id())


## Whether [method _step_rows] ran in the batch open now, and for which crowd.
static var _rows_on := false
static var _row_bodies: Array = []  # perf-lint: allow untyped_array the plain VarArray FcClient already holds
static var _row_nobody: Array = []  # perf-lint: allow untyped_array the same shape, always empty
static var _row_settings := PackedFloat64Array([1.0, 0.0, 0.0])


func _step_rows(bodies: Array, rows: PackedFloat64Array) -> PackedFloat64Array:  # perf-lint: allow untyped_array the plain VarArray FcClient already holds
	if not _render_open or FcWeaponIcons.shared.sprites:
		return rows
	_rows_on = true
	_row_bodies = bodies
	_write_gate_rules()
	_row_settings[0] = 1.0 if pose_skip_enabled else 0.0
	_row_settings[1] = float(HELD_RETELL)
	_row_settings[2] = float(AwWeaponNet.FIRE_SEQ_WRAP)
	var lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var left: PackedFloat64Array = _render.crowd_step(_crowd_ids, rows, _q_gate_rules, _row_settings)
	if lap != 0: FcFrameProbe.lap(&"b_rows", lap)
	return left


# native-twin: GSSimRemoteRender.crowd_drop
func _row_drop() -> void:
	_row_armed = false
	if _render == null:
		return
	if _clip_armed:
		_clip_take_back()
	var min_dt: float = _render.crowd_drop(get_instance_id())
	if not is_nan(min_dt):
		_anim_min_dt = min_dt

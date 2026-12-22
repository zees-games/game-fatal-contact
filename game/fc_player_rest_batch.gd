@tool
extends "fc_player_render_state.gd"

## The rest of every remote body's present, queued for one gs-sim call a frame (fc_player.gd opens and closes the batch).

## Remote bodies whose rest of [method present] waits for [method close_render_batch], written by index and kept sized.
static var _q_rest: Array[Node3D] = []
static var _q_rest_drawn: Array[GSFpsState] = []
static var _q_rest_delta := PackedFloat64Array()
static var _q_rest_n := 0
## What [method _rest_queued] would answer on an error: every body is visited.
static var _no_rest := PackedFloat64Array([-1.0])
## Values per row of the native anim gate's input (see `GSSimRemoteRender.gate`), its rows and ids for the queued
## bodies (written by [method _defer_rest]), and the rules every body shares.
const GATE_IN := 12
static var _q_gate_ids := PackedInt64Array()
static var _q_gate_rows := PackedFloat64Array()
static var _q_gate_rules := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0])
## One body's gate counters at a hand-over (`_gate_slot`), reused.
static var _q_gate_seed := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])


## Every queued body's anim gate in one gs-sim call, then [method _animate_figure] for each clip that steps. False
## (nothing done) on a wrong-sized answer, an error the extension already printed: the script gates the frame.
static func _gate_queued(n: int) -> bool:
	var t := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	_size_gate(n)
	var steps: PackedFloat64Array = _render.gate(_q_gate_ids, _q_gate_rows, _q_gate_rules)
	if t != 0: t = FcFrameProbe.lap(&"r_gate", t)
	if steps.size() != n:
		return false
	for i in n:
		_apply_gate(i, steps[i])
	if t != 0: FcFrameProbe.lap(&"r_anim", t)
	return true


## [method _gate_queued] with a library that lists only the bodies with work: three per body, its index, flags (1 its
## clip steps, 2 [method _present_tail] has work) and its step. Not a multiple of three on an error: every body is visited.
static func _rest_queued(n: int) -> PackedFloat64Array:
	var t := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	_size_gate(n)
	var due: PackedFloat64Array = _render.rest(_q_gate_ids, _q_gate_rows, _q_gate_rules)
	if t != 0: t = FcFrameProbe.lap(&"r_gate", t)
	if due.size() % 3 != 0:
		return due
	var next := 0
	for k in range(0, due.size(), 3):
		var i := int(due[k])
		var flags := int(due[k + 1])
		if render_parity:
			_count_unlisted(next, i)
			next = i + 1
			_count_tail(i, (flags & 2) != 0)
		if (flags & 1) != 0:
			_apply_gate(i, due[k + 2])
		elif render_parity:
			_apply_gate(i, NAN)
	if render_parity:
		_count_unlisted(next, n)
	if t != 0: FcFrameProbe.lap(&"r_anim", t)
	return due


## Render parity for the bodies [param from] up to [param to] the native rest left out.
static func _count_unlisted(from: int, to: int) -> void:
	for i in range(from, to):
		_count_tail(i, false)
		_apply_gate(i, NAN)


static func _count_tail(i: int, native: bool) -> void:
	var body = _q_rest[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
	if is_instance_valid(body) and not _parity_count(&"r_rest", native == (body._tail_wanted() or not body.is_alive())):
		GSLog.warn(RENDER_PARITY_CHANNEL, "render parity r_rest", {"body": str(body.name), "native": native})  # perf-lint: allow all a render parity mismatch only


## Cuts the gate's rows to this frame's [param n] bodies and writes the rules every body shares.
static func _size_gate(n: int) -> void:
	if _q_gate_ids.size() != n:
		_q_gate_ids.resize(n)
		_q_gate_rows.resize(n * GATE_IN)
	_q_gate_rules[0] = 1.0 if anim_gate_enabled else 0.0
	_q_gate_rules[1] = float(anim_gate_every)
	_q_gate_rules[2] = still_anim_hz
	_q_gate_rules[3] = STILL_AFTER_SEC
	_q_gate_rules[4] = STILL_SPEED2


## Steps queued body [param i]'s figure by [param step], the native gate's answer (NAN = it waits).
static func _apply_gate(i: int, step: float) -> void:
	var body = _q_rest[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
	if not is_instance_valid(body):
		return
	if render_parity:
		var want: float = body._anim_gate_step(_q_rest_delta[i], _q_rest_drawn[i])
		if not _parity_count(&"r_gate", want == step or (is_nan(want) and is_nan(step))):
			GSLog.warn(RENDER_PARITY_CHANNEL, "render parity r_gate", {"body": str(body.name), "step": [step, want]})  # perf-lint: allow all a render parity mismatch only
			_render.gate_seed(_q_gate_ids[i], body._gate_slot())
	if not is_nan(step):
		body._animate_figure(_q_rest_drawn[i], step)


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
	if _batch_gate:
		_queue_gate(i, delta, drawn)


## Writes this body's row of the native anim gate at queue index [param i], handing its counters to the gate the
## first present it takes the body over.
func _queue_gate(i: int, delta: float, drawn: GSFpsState) -> void:
	var id := get_instance_id()
	if not _gate_native:
		_render.gate_seed(id, _gate_slot())
		_gate_native = true
		if _render_due_ready():
			_tail_told = _tail_wanted()
			_render.rest_set(id, _tail_told)
	if _q_gate_ids.size() <= i:
		_q_gate_ids.resize(i + 1)
		_q_gate_rows.resize((i + 1) * GATE_IN)
	_q_gate_ids[i] = id
	var r := i * GATE_IN
	var v := drawn.velocity
	_q_gate_rows[r] = _anim_min_dt
	_q_gate_rows[r + 1] = drawn.yaw
	_q_gate_rows[r + 2] = drawn.pitch
	_q_gate_rows[r + 3] = drawn.crouch_fraction
	_q_gate_rows[r + 4] = float(drawn.mode)
	_q_gate_rows[r + 5] = float(_still_seq_now())
	_q_gate_rows[r + 6] = windup
	_q_gate_rows[r + 7] = v.x
	_q_gate_rows[r + 8] = v.y
	_q_gate_rows[r + 9] = v.z
	_q_gate_rows[r + 10] = 1.0 if is_alive() else 0.0
	_q_gate_rows[r + 11] = delta


## This body's gate counters in `GSSimRemoteRender.gate_slot`'s order, in a shared buffer read at once.
func _gate_slot() -> PackedFloat64Array:
	_q_gate_seed[0] = _anim_owed
	_q_gate_seed[1] = _anim_phase
	_q_gate_seed[2] = float(_anim_frames)
	_q_gate_seed[3] = _still_key.x
	_q_gate_seed[4] = _still_key.y
	_q_gate_seed[5] = _still_key.z
	_q_gate_seed[6] = _still_key.w
	_q_gate_seed[7] = float(_still_seq)
	_q_gate_seed[8] = _still_for
	return _q_gate_seed


## The script gate takes this body back from the native one: its counters become what the native gate kept.
func _gate_take_back() -> void:
	_gate_native = false
	if _render == null:
		return
	var s: PackedFloat64Array = _render.gate_slot(get_instance_id())
	if s.size() != 9:
		return
	_anim_owed = s[0]
	_anim_phase = s[1]
	_anim_frames = int(s[2])
	_still_key = Vector4(s[3], s[4], s[5], s[6])
	_still_seq = int(s[7])
	_still_for = s[8]


func _notification(what: int) -> void:
	# The native gate keeps a body's counters until told: a freed body is forgotten there.
	if what == NOTIFICATION_PREDELETE and _gate_native and _render != null:
		_render.forget(get_instance_id())


## The shot count [method _still] compares: the mirrored one, else the gun's.
func _still_seq_now() -> int:
	return mirror_fire_seq if mirrored else (weapons.fire_seq if weapons != null else 0)

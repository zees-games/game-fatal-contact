@tool
extends "fc_player_clip_rows.gd"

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
	_write_gate_rules()


## The anim gate's rules as they are now, for `gate`, `rest` and `crowd_step`.
static func _write_gate_rules() -> void:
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


## Whether [method _step_rows] ran in the batch open now, for which crowd, and what its armed bodies have left for the
## script: quads of the body's index in the crowd, the ROW_* bits, the clip step and the delta it was presented with.
static var _rows_on := false
static var _row_bodies: Array = []  # perf-lint: allow untyped_array the plain VarArray FcClient already holds
static var _row_nobody: Array = []  # perf-lint: allow untyped_array the same shape, always empty
static var _row_work := PackedFloat64Array()
const ROW_CLIP := 1
const ROW_TAIL := 2
const ROW_TOLD := 4
const ROW_TAG := 8
static var _row_settings := PackedFloat64Array([1.0, 0.0, 0.0])
static var _row_refs := PackedInt64Array([0, 0, 0, 0, 0, 0, 0])
static var _row_nums := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
## The player script itself, once seen: a script extending it may override any part of a present, so it never arms.
static var _row_script: Script = null


func _step_rows(bodies: Array, rows: PackedFloat64Array) -> PackedFloat64Array:  # perf-lint: allow untyped_array the plain VarArray FcClient already holds
	if not (native_r_rows and _render != null and _render_open and _batch_held and _batch_gate and _batch_pose and _batch_due
			and _batch_anim and _batch_tag and present_ablate == 0 and not render_parity and _render_rows_ready()) or FcWeaponIcons.shared.sprites:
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


# native-twin: GSSimRemoteRender.crowd_work
func _rows_tags() -> void:
	if not _rows_on:
		return
	if _clips_native():
		_row_clips = _render.crowd_clips(AwWeaponNet.FIRE_SEQ_WRAP)
	_row_work = _render.crowd_work(_tag_epoch if _tags_watched else -1)
	for k: int in range(0, _row_work.size(), 4):
		if (int(_row_work[k + 1]) & ROW_TAG) == 0:
			continue
		var b = _row_bodies[int(_row_work[k])]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if not is_instance_valid(b):
			continue
		if _tags_watched and b._tag_quiet == _tag_epoch and b.team == b._tag_quiet_team:
			continue
		if not (_batch_steady and b._tag_rests()):
			b._present_health_tag(_row_work[k + 3])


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


## Tells the held guns their numbers again, where the native gate asked for it.
static func _rows_tell() -> void:
	for k: int in range(0, _row_work.size(), 4):
		if (int(_row_work[k + 1]) & ROW_TOLD) == 0:
			continue
		var b = _row_bodies[int(_row_work[k])]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if is_instance_valid(b) and b.held != null:
			b._tell_held(b._held_told_id, b._row_held_state(), b.mirror_charge)


## Steps the clips due this frame, into the queue [method _apply_queued_anim] writes in one call.
# hot-script: visits only the clips gs-sim says step, to call the figure nodes themselves
static func _rows_animate() -> void:
	for k: int in range(0, _row_clips.size(), CLIP_WIDTH):
		var b = _row_bodies[int(_row_clips[k])]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if not is_instance_valid(b) or b.controller == null or b.figure == null:
			continue
		var drawn: GSFpsState = b.controller.state
		if drawn.wall_normal != Vector3.ZERO:
			drawn.wall_normal = Vector3.ZERO  # an armed body is on no wall
		if not b.body_mesh.visible:
			b._row_drop()
			b._animate_figure(drawn, _row_clips[k + 2])  # hidden: the script freezes it
			continue
		b._clip_step(_row_clips[k + 1], _row_clips[k + 2], int(_row_clips[k + 3]), _row_clips[k + 4])
		if b.figure.state == GSPlayerAnimState.DEAD:
			b._row_drop()
	for k: int in range(0, _row_work.size(), 4):
		if (int(_row_work[k + 1]) & ROW_CLIP) == 0:
			continue
		var b = _row_bodies[int(_row_work[k])]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if not is_instance_valid(b) or b.controller == null or b.figure == null:
			continue
		var drawn: GSFpsState = b.controller.state
		if drawn.wall_normal != Vector3.ZERO:
			drawn.wall_normal = Vector3.ZERO  # an armed body is on no wall
		b._animate_figure(drawn, _row_work[k + 2])
		if b._row_armed and b.figure.state == GSPlayerAnimState.DEAD:
			b._row_drop()


## Runs the tails due this frame (spawn bubble, crest, fall).
static func _rows_tail() -> void:
	for k: int in range(0, _row_work.size(), 4):
		if (int(_row_work[k + 1]) & ROW_TAIL) == 0:
			continue
		var b = _row_bodies[int(_row_work[k])]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if is_instance_valid(b) and b.controller != null:
			b._present_tail(_row_work[k + 3], b.controller.state)


## Arms every body the script presented this frame that has settled, and ends the crowd's turn.
# hot-script: visits only the bodies the script presented this frame, to hand them to gs-sim
static func _rows_done(n: int) -> void:
	for i in n:
		var b = _q_rest[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if is_instance_valid(b) and not b._row_armed:
			b._row_arm()
			if b._row_armed:
				b._clip_arm()
	if _clips_native():
		_rows_clip_arm()
	_rows_on = false
	_row_bodies = _row_nobody
	_row_work.clear()
	_row_clips.clear()


## Offers the clip rows of the armed bodies the script still stepped this frame (a gun not in the hand yet, a charge).
# hot-script: visits only the bodies gs-sim handed back this frame
static func _rows_clip_arm() -> void:
	for k: int in range(0, _row_work.size(), 4):
		if (int(_row_work[k + 1]) & ROW_CLIP) == 0:
			continue
		var b = _row_bodies[int(_row_work[k])]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if is_instance_valid(b) and b._row_armed:
			b._clip_arm()


## The bits [method _tell_held] takes for a remote body with its gun in hand.
func _row_held_state() -> int:
	return (int(mirror_reloading) << 1) | 8


## Arms this body's row when nothing about it needs the script: a settled remote body, alive, holding the gun it was last told of.
func _row_arm() -> void:
	if not mirrored or camera != null or interpolate_body or beyond_figure or mirror_switching or _held_waits or _near_hide_due:
		return
	if controller == null or health == null or body_mesh == null or held == null or figure == null or body_motion == null:
		return
	if not _held_native or not _gate_native or not held.visible or _held_sprite != null or mirror_fitted != _held_fitted:
		return
	if mirror_weapon != _held_told_id or held.equipped() != mirror_weapon or not is_alive():
		return
	if figure.state == GSPlayerAnimState.DEAD or controller.state.is_wall_running():
		return
	if _fore_figure != figure or (_fore_node != null and not is_instance_valid(_fore_node)):
		return
	var yaw := body_motion.body_yaw()
	var roll := body_motion.body_roll()
	if absf(yaw) > POSE_SETTLED_DEG or absf(roll) > POSE_SETTLED_DEG or not _row_plain():
		return
	var skin: Object = figure.mesh()
	_row_refs[0] = get_instance_id()
	_row_refs[1] = controller.get_instance_id()
	_row_refs[2] = health.get_instance_id()
	_row_refs[3] = body_mesh.get_instance_id()
	_row_refs[4] = skin.get_instance_id() if skin != null else 0
	_row_refs[5] = held.get_instance_id()
	_row_refs[6] = _fore_node.get_instance_id() if _fore_node != null else 0
	_row_nums[0] = yaw
	_row_nums[1] = roll
	_row_nums[2] = float(_row_held_state())
	_row_nums[3] = float(mirror_fire_seq)
	_row_nums[4] = mirror_charge
	_row_nums[5] = windup
	_row_nums[6] = _anim_min_dt
	_row_nums[7] = float(_tag_quiet) if _tag_quiet_team == team else -1.0
	_row_armed = _render.crowd_arm(_row_refs, _row_nums)


## Whether this body runs the player script itself, not one extending it.
func _row_plain() -> bool:
	var own: Script = get_script()
	if _row_script == null and own.resource_path.ends_with("/fc_player.gd"):
		_row_script = own
	return own == _row_script

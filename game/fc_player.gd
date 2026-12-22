@tool
extends "fc_player_render_state.gd"

## Remote bodies whose rest of [method present] waits for [method close_render_batch], written by index and kept sized.
static var _q_rest: Array[Node3D] = []
static var _q_rest_drawn: Array[GSFpsState] = []
static var _q_rest_delta := PackedFloat64Array()
static var _q_rest_n := 0
## Values per row of the native anim gate's input (see `GSSimRemoteRender.gate`), its rows and ids for the queued
## bodies (written by [method _defer_rest]), and the rules every body shares.
const GATE_IN := 12
static var _q_gate_ids := PackedInt64Array()
static var _q_gate_rows := PackedFloat64Array()
static var _q_gate_rules := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0])
## One body's gate counters at a hand-over (`_gate_slot`), reused.
static var _q_gate_seed := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])

## Whether the native anim gate holds this body's gate counters (the script's `_anim_*` and `_still_*` go stale until
## [method _gate_take_back]); seeded from them when it takes the body over.
var _gate_native := false


## The most the view may roll in total, in degrees: the movement roll (strafe, slide, wall-run: capped at
## its own `roll_limit`), the camera shake and a hit's flinch each stay small alone but summed they stacked
## to a canted view (the owner's "my view was slanted"). Every one of them decays, so this only bounds the peak.
const ROLL_TOTAL_LIMIT_DEG := 6.0


## The camera's roll in radians: [param effects_rad] (shake and flinch) plus [param motion_deg] (movement), bounded by [constant ROLL_TOTAL_LIMIT_DEG].
static func view_roll(effects_rad: float, motion_deg: float) -> float:
	return clampf(effects_rad + deg_to_rad(motion_deg), -deg_to_rad(ROLL_TOTAL_LIMIT_DEG), deg_to_rad(ROLL_TOTAL_LIMIT_DEG))


## The most the view may look up or down in total, in degrees. The look pitch alone stops at the poles, but the recoil
## punch, the landing nod and the scope breath are added on top: past 90 the camera flips over the zenith and the view
## runs upside down.
const PITCH_TOTAL_LIMIT_DEG := 89.0


## The camera's pitch in radians: the look [param pitch_deg] plus the view effects [param effects_deg], held short of the poles.
static func view_pitch(pitch_deg: float, effects_deg: float) -> float:
	return deg_to_rad(clampf(pitch_deg + effects_deg, -PITCH_TOTAL_LIMIT_DEG, PITCH_TOTAL_LIMIT_DEG))


## Opens this frame's native render stages (cl_native_r_held, cl_native_r_tag, cl_native_r_anim, cl_native_r_gate,
## cl_native_r_pose): each remote body's present queues its turn, gun, tag and the rest of its present for [method close_render_batch].
## Without the gs-sim module every stage stays in script.
static func open_render_batch() -> void:
	var r := _render_native() if remote_pipeline_native and (native_r_held or native_r_tag or native_r_anim or native_r_gate or native_r_pose) else null
	_batch_held = native_r_held and r != null
	_batch_tag = native_r_tag and r != null
	_batch_anim = native_r_anim and r != null
	_batch_gate = native_r_gate and r != null and _render_gate_ready()
	_batch_pose = native_r_pose and r != null and _render_pose_ready()
	_view_read = false
	_render_open = _batch_held or _batch_tag or _batch_anim or _batch_gate or _batch_pose
	if not _render_said:
		_render_said = true
		print("fc present: native render stages %s (held=%s tag=%s anim=%s gate=%s pose=%s)" % ["on" if _render_open else "off, script only", # perf-lint: allow string_build printed once per process check-logging: allow print
			_batch_held, _batch_tag, _batch_anim, _batch_gate, _batch_pose])


## Runs the stages queued since [method open_render_batch]: every gun in one gate call, every tag in one placement,
## then every anim gate (in one call, or each body's in script) and the figure numbers of the clips that step (in one
## call), then the rest of each body's present, in the order presented.
static func close_render_batch() -> void:
	if not _render_open:
		return
	_render_open = false
	var n := _q_rest_n
	_q_rest_n = 0
	# Sub-spans of b_figures, only in a recording (FcFrameProbe.fine).
	var lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	# The turns first: a body's gun and tag were queued after its pose, and are applied after it here too.
	if _batch_pose:
		_apply_queued_poses()
	if lap != 0: lap = FcFrameProbe.lap(&"rb_pose", lap)
	if _batch_held:
		_apply_queued_held()
	if lap != 0: lap = FcFrameProbe.lap(&"rb_held", lap)
	if _batch_tag:
		_place_queued_tags()
	if lap != 0: FcFrameProbe.lap(&"rb_tags", lap)
	_anim_queueing = _batch_anim
	if not (_batch_gate and _gate_queued(n)):
		for i in n:
			var body = _q_rest[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
			if is_instance_valid(body):
				body._present_anim_gate(_q_rest_delta[i], _q_rest_drawn[i])
	_anim_queueing = false
	if _batch_anim:
		_apply_queued_anim()
	lap = Time.get_ticks_usec() if FcFrameProbe.fine else 0
	for i in n:
		var body = _q_rest[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if is_instance_valid(body):
			body._present_tail(_q_rest_delta[i], _q_rest_drawn[i])
		_q_rest[i] = null
		_q_rest_drawn[i] = null
	if lap != 0: FcFrameProbe.lap(&"rb_tail", lap)
	_batch_held = false
	_batch_tag = false
	_batch_anim = false
	_batch_gate = false
	_batch_pose = false


## Every queued body's anim gate in one gs-sim call, then [method _animate_figure] for each clip that steps. False
## (nothing done) on a wrong-sized answer, an error the extension already printed: the script gates the frame.
static func _gate_queued(n: int) -> bool:
	var t := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	if _q_gate_ids.size() != n:
		_q_gate_ids.resize(n)
		_q_gate_rows.resize(n * GATE_IN)
	_q_gate_rules[0] = 1.0 if anim_gate_enabled else 0.0
	_q_gate_rules[1] = float(anim_gate_every)
	_q_gate_rules[2] = still_anim_hz
	_q_gate_rules[3] = STILL_AFTER_SEC
	_q_gate_rules[4] = STILL_SPEED2
	var steps: PackedFloat64Array = _render.gate(_q_gate_ids, _q_gate_rows, _q_gate_rules)
	if t != 0: t = FcFrameProbe.lap(&"r_gate", t)
	if steps.size() != n:
		return false
	for i in n:
		var body = _q_rest[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if not is_instance_valid(body):
			continue
		var step := steps[i]
		if render_parity:
			var want: float = body._anim_gate_step(_q_rest_delta[i], _q_rest_drawn[i])
			if not _parity_count(&"r_gate", want == step or (is_nan(want) and is_nan(step))):
				GSLog.warn(RENDER_PARITY_CHANNEL, "render parity r_gate", {"body": str(body.name), "step": [step, want]})  # perf-lint: allow all a render parity mismatch only
				_render.gate_seed(_q_gate_ids[i], body._gate_slot())
		if not is_nan(step):
			body._animate_figure(_q_rest_drawn[i], step)
	if t != 0: FcFrameProbe.lap(&"r_anim", t)
	return true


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


## Draws this player at where they are BETWEEN ticks. Called once per rendered frame.
##
## [b]Nothing in this family rendered between ticks until it was measured.[/b]
## `GSFpsController.render_state` has interpolated between the last two ticks since the
## controller was written and is documented as the cure for exactly this stutter; its
## guard was `if drive != Drive.LOCAL: return state`, and `LOCAL` is the drive no
## networked game uses. Measured at 60 frames against a 128-tick server, drawing at the
## last tick instead: the camera advanced 74 mm on six frames out of seven and 112 mm on
## the seventh — **a 47% change in apparent speed, eight times a second**.
##
## The other half is that the engine must run at the SERVER's tick rate. The fraction a
## renderer interpolates at is a fraction through a physics frame, which is a fraction
## through a tick only while the two rates agree, so either fix alone measures as no
## better than doing nothing. `FcNetBridge._adopt_tick_rate` is the other half.
##
## View angles are deliberately NOT interpolated, and they never juddered: mouse motion
## is delivered once per frame and the sampler consumes everything pending, so whichever
## tick runs next absorbs exactly that frame's motion. Blending it would add a tick of
## latency to aiming to fix nothing.
func present(delta: float) -> void:
	if controller == null:
		return

	var drawn := (
		_render_state(drawn_alpha) if camera != null or interpolate_body
		else controller.state
	)

	if camera != null:
		# This frame's view and what is left of the last corrections, from the client. A
		# copy rather than the state: render_state duplicates, and the state is the tick's.
		if view_now != null or drawn_offset != Vector3.ZERO:
			drawn = drawn.duplicate_state() if drawn == controller.state else drawn
			drawn.position += drawn_offset
			if view_now != null:
				drawn.yaw = (view_now as Vector2).x
				drawn.pitch = (view_now as Vector2).y
		# Written globally, not by moving this node: it is the controller's body, and
		# reconciliation would read the move back as what the client is showing.
		if view != null:
			view.global_position = (
				controller.motor.eye_position(drawn)
				if controller.motor != null
				else drawn.position + Vector3(0.0, eye_height(), 0.0)
			) - Vector3(0.0, _absorb_step(drawn_alpha, delta), 0.0)

		_present_view_model(drawn)
		_aim_camera(drawn, delta)
		_view_read = false
	elif body_mesh != null:
		# A remote player. Its node is moved by `_net_interpolated`, so all that is
		# left is to face it the way its yaw says -- unless this machine ticks it, when
		# the body is drawn between ticks here (see `interpolate_body`). The node stays
		# where the tick put it: the hitboxes hang off it and are the simulation's.
		var yaw := drawn.yaw
		if interpolate_body:
			if body_mesh.global_position != drawn.position:
				body_mesh.global_position = drawn.position
			var alpha := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
			yaw = rad_to_deg(lerp_angle(deg_to_rad(_yaw_before_tick), deg_to_rad(drawn.yaw), alpha))
		if present_ablate != 0:
			_ablated_present(drawn, delta)
			return
		# Per-body sub-spans, only in a recording ([member FcFrameProbe.fine]): outside one, a few dozen bodies times
		# seven clock reads and probe calls a frame bought nothing.
		var t := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		_pose_body(drawn, yaw, delta, true)
		if t != 0: t = FcFrameProbe.lap(&"r_pose", t)
		_present_held(true)
		if t != 0: t = FcFrameProbe.lap(&"r_held", t)
		if not _tags_watched or _tag_quiet != _tag_epoch or team != _tag_quiet_team:
			_present_health_tag(delta)
		if t != 0: FcFrameProbe.lap(&"r_tag", t)
		if _render_open:
			_defer_rest(delta, drawn)
			return

	_present_rest(delta, drawn)


## Places the local camera for this frame on the drawn state: the recoil punch, the landing dip, roll and widening,
## then third person or the own body, and the field of view.
func _aim_camera(drawn: GSFpsState, delta: float) -> void:
	var punch := recoil_view.step(delta, is_alive())

	# The landing dip, the roll and the widening, once a frame from the drawn state.
	var dip := 0.0
	var nod := 0.0
	var lean := 0.0
	var widen := 0.0
	if camera_motion != null:
		_kick_landing(drawn)
		camera_motion.advance(drawn, delta)
		dip = camera_motion.eye_drop()
		nod = camera_motion.pitch()
		lean = camera_motion.roll()
		widen = camera_motion.fov_added()

	var shift := camera_motion.eye_shift() if camera_motion != null else Vector3.ZERO
	camera.global_position = view.global_position + camera_offset + Vector3(0.0, dip, 0.0) + shift
	camera.global_rotation = Vector3(
		view_pitch(drawn.pitch, punch.x + nod + _scope_breath.y), deg_to_rad(drawn.yaw + punch.y + _scope_breath.x),
		view_roll(camera_roll, lean)
	)
	if third_person and camera.current:
		_place_third_person(drawn, delta)
	else:
		_place_own_body(drawn, delta)
	# Widened from the player's own field of view, then zoomed by the aim: a scope at a run
	# is the scope's zoom of a slightly wider lens, and nothing compounds frame to frame.
	camera.fov = (_base_fov + widen) * _view_fov_scale


func _present_rest(delta: float, drawn: GSFpsState) -> void:
	_present_anim_gate(delta, drawn)
	_present_tail(delta, drawn)


## The figure's half of [method _present_rest]: the anim gate, then [method _animate_figure].
func _present_anim_gate(delta: float, drawn: GSFpsState) -> void:
	var t := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	if _gate_native:
		_gate_take_back()
	var step := _anim_gate_step(delta, drawn)
	if not is_nan(step):
		_animate_figure(drawn, step)
	if t != 0: FcFrameProbe.lap(&"r_anim", t)


## The anim gate (`GSSimRemoteRender.gate` is its native twin): the game time the clip steps by this present, or NAN
## while it waits. Counts on this body's `_anim_*` and `_still_*` members.
func _anim_gate_step(delta: float, drawn: GSFpsState) -> float:
	var gate := _anim_min_dt
	if camera == null and gate > 0.0 and still_anim_hz > 0.0 and _still(drawn, delta):
		gate = maxf(gate, 1.0 / still_anim_hz)
	if camera == null and anim_gate_enabled and gate > 0.0:
		# A remote body in plain view past ANIM_GATE_NEAR: the clip advances at most every _anim_min_dt of game time,
		# the skipped time carried. Nobody sees a 30 Hz walk cycle at 8 m or a 20 Hz one at 20 m.
		if _anim_phase < 0.0:
			_anim_phase = fmod(float(get_instance_id() % 1000) * 0.618034, 1.0) * gate
		if _anim_frames < 0:
			_anim_frames = get_instance_id() % anim_gate_every
		_anim_owed += delta
		_anim_frames += 1
		if _anim_owed + _anim_phase >= gate and _anim_frames >= anim_gate_every:
			var owed := _anim_owed
			_anim_owed = 0.0
			_anim_phase = 0.0
			_anim_frames = 0
			return owed
		return NAN
	var step := delta + _anim_owed
	_anim_owed = 0.0
	_anim_phase = -1.0
	_anim_frames = -1
	return step


## Lays a level crest flat: its axes the world's, turned only with the body's yaw (the crown mount nods and crouches with the head).
func _level_crest() -> void:
	var ahead := -global_basis.z
	_crest.global_basis = Basis(Vector3.UP, atan2(-ahead.x, -ahead.z)).scaled(_crest.global_basis.get_scale())


## What [method _present_rest] does after the figure: beacon, bubble, mend.
func _present_tail(delta: float, drawn: GSFpsState) -> void:
	# Each call is skipped when it would do nothing: no beacon or bubble shown or wanted, nothing broken to mend. At 127 bodies
	# the three calls a frame were most of this tail, and almost every body has none of the three.
	var t := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	if _crest_level and is_instance_valid(_crest) and _crest.visible:
		_level_crest()
	_respawn_hidden = respawn_at.x != INF and respawn_waiting(drawn.position)
	if _respawn_hidden:
		_hold_for_respawn()
	if beacon or beacon_marker != null:
		_present_beacon(delta, drawn.position)
	if t != 0: t = FcFrameProbe.lap(&"r_beacon", t)
	if protected_view or protection_bubble != null:
		_present_bubble(drawn.position)
	if t != 0: t = FcFrameProbe.lap(&"r_bubble", t)
	# Still called on a dead body: it notes the death a respawn mends after.
	if _severed or _fell or not _broken.is_empty() or not is_alive():
		_mend_body()
	if t != 0: FcFrameProbe.lap(&"r_mend", t)

## Whether this remote body has stood still for [constant STILL_AFTER_SEC]: no speed, alive, and the same yaw, pitch,
## crouch, mode and shot count as at its last present. Any change restarts the count, so the very present it moves is full rate.
func _still(drawn: GSFpsState, delta: float) -> bool:
	var seq := _still_seq_now()
	var key := Vector4(drawn.yaw, drawn.pitch, drawn.crouch_fraction, float(drawn.mode))
	if key != _still_key or seq != _still_seq or windup >= 0.0 or drawn.velocity.length_squared() > STILL_SPEED2 or not is_alive():
		_still_key = key
		_still_seq = seq
		_still_for = 0.0
		return false
	_still_for += delta
	return _still_for >= STILL_AFTER_SEC


## The shot count [method _still] compares: the mirrored one, else the gun's.
func _still_seq_now() -> int:
	return mirror_fire_seq if mirrored else (weapons.fire_seq if weapons != null else 0)


## Probe only: the remote half of [method present] with the parts [member present_ablate] names left out.
func _ablated_present(drawn: GSFpsState, delta: float) -> void:
	if held != null and (present_ablate & 4) != 0:
		held.set_ticking(false)
	if (present_ablate & 8) == 0:
		_pose_body(drawn, drawn.yaw, delta)
		_present_health_tag(delta)
	if (present_ablate & 2) == 0:
		_present_held()
	if (present_ablate & 1) == 0:
		_animate_figure(drawn, delta)

## [method present] for a remote body, one frame in [constant LOD_EVERY] while it is behind or
## beside the viewer. Only the drawing is thinned: the tick and the hitboxes are untouched.
func present_lod(delta: float, eye: Vector3, forward: Vector3, frustum: Array = []) -> void:
	if camera == null and present_remote_paused:
		return
	var to := global_position - eye
	var d2 := to.length_squared()
	if camera == null:
		_set_beyond_figure(figure != null and figure_draw_range > 0.0 and d2 > figure_draw_range * figure_draw_range)
	if camera == null and present_lod_enabled:
		var every := 1
		var min_dt := 0.0
		_anim_min_dt = 0.0
		if d2 > LOD_NEAR * LOD_NEAR and _out_of_sight(to, d2, forward, frustum):
			every = lod_off_every
			min_dt = LOD_OFF_DT
			_anim_min_dt = ANIM_GATE_OFF_DT
		elif d2 > _lod_farthest2:
			every = 4
			min_dt = LOD_FARTHEST_DT
			_anim_min_dt = ANIM_GATE_FAR_DT
		elif d2 > _lod_far2:
			every = 2
			min_dt = LOD_FAR_DT
			_anim_min_dt = ANIM_GATE_FAR_DT
		elif d2 > _anim_far2:
			_anim_min_dt = ANIM_GATE_FAR_DT
		elif d2 > _anim_near2:
			_anim_min_dt = ANIM_GATE_DT
		delta = _thinned(delta, every, min_dt)
		if delta < 0.0:
			return
	_lod_frames = 0
	_lod_delta = 0.0
	present(delta)

## [method present_lod] with the judgement already made by [method classify_crowd]: [param code] is this body's entry and
## [param eye] the viewer's. The same tier, the same thinning, the same present as the script judging it itself.
func present_lod_coded(delta: float, code: int, eye: Vector3) -> void:
	if camera == null and present_remote_paused:
		return
	if camera == null:
		_set_beyond_figure(figure != null and (code & CODE_BEYOND_FIGURE) != 0)
	if camera == null and present_lod_enabled:
		var tier := code & 7
		# The one part that is not arithmetic: a body in the frustum and past LOD_NEAR is off if the world hides it.
		if (code & CODE_OCCLUSION) != 0 and _behind_world(eye):
			tier = 5
		var every := 1
		var min_dt := 0.0
		match tier:
			5:
				every = lod_off_every
				min_dt = LOD_OFF_DT
				_anim_min_dt = ANIM_GATE_OFF_DT
			4:
				every = 4
				min_dt = LOD_FARTHEST_DT
				_anim_min_dt = ANIM_GATE_FAR_DT
			3:
				every = 2
				min_dt = LOD_FAR_DT
				_anim_min_dt = ANIM_GATE_FAR_DT
			2:
				_anim_min_dt = ANIM_GATE_FAR_DT
			1:
				_anim_min_dt = ANIM_GATE_DT
			_:
				_anim_min_dt = 0.0
		delta = _thinned(delta, every, min_dt)
		if delta < 0.0:
			return
	_lod_frames = 0
	_lod_delta = 0.0
	present(delta)

## The thinning of one body's present: the delta to present with, or -1 when this frame is skipped. A body drawn every
## [param every] frames and at least [param min_dt] game seconds apart.
func _thinned(delta: float, every: int, min_dt: float) -> float:
	_set_held_lod(every > 1)
	if every > 1:
		_lod_frames += 1
		_lod_delta += delta
		# A frame count alone is 300 presents a second at 1200 fps; the minimum game time keeps the thinning a rate.
		if _lod_frames < every or (anim_gate_enabled and _lod_delta < min_dt):
			return -1.0
		return _lod_delta
	return delta

## Whether this body, [param to] metres from the eye, cannot be on screen this frame: outside the camera's real frustum
## (the six planes of `Camera3D.get_frustum`, a sphere of [constant LOD_RADIUS] round the chest) when given, else behind
## or beside the view axis. A body that comes into view is presented in full that same frame, so only what nobody sees is thinned.
func _out_of_sight(to: Vector3, d2: float, forward: Vector3, frustum: Array) -> bool:
	if frustum.is_empty() or not lod_frustum:
		return to.dot(forward) < LOD_CONE * sqrt(d2)
	var centre := global_position + Vector3(0.0, 1.0, 0.0)
	for plane: Plane in frustum:
		if plane.distance_to(centre) > LOD_RADIUS:
			return true
	return occlusion_enabled and _behind_world(global_position - to)

## Whether the solid world hides the chest, the head and the knee of this body from [param eye]. Cached for
## [constant OCCLUSION_RECHECK_MSEC]: a body stepping out from behind a corner is presented at the thinned rate for at
## most that long, then in full. A body with no world mask or outside the tree is never hidden.
const _OCCLUSION_LIFTS: Array[float] = [1.0, 1.7, 0.4]
var _occlusion_query: PhysicsRayQueryParameters3D = null

func _behind_world(eye: Vector3) -> bool:
	var now := Time.get_ticks_msec()
	if now < _occlusion_next_msec:
		return _occluded
	_occlusion_next_msec = now + OCCLUSION_RECHECK_MSEC
	_occluded = false
	if TagRules.occluder_mask == 0 or not is_inside_tree():
		return false
	var space := get_world_3d().direct_space_state
	var feet := global_position
	# One query reused: create()'s defaults are new()'s, so only the ends and the mask change.
	if _occlusion_query == null:
		_occlusion_query = PhysicsRayQueryParameters3D.new()  # perf-lint: allow alloc once a body
	var query := _occlusion_query
	query.from = eye
	query.collision_mask = TagRules.occluder_mask
	for lift: float in _OCCLUSION_LIFTS:
		query.to = feet + Vector3(0.0, lift, 0.0)
		if space.intersect_ray(query).is_empty():
			return false
	_occluded = true
	return true

## Hides what a culled figure carries the frame it passes [member figure_draw_range] (a thinned body
## is presented only every few frames, which would leave its gun in the sky until then).
func _set_beyond_figure(far: bool) -> void:
	if far == beyond_figure:
		return
	beyond_figure = far
	if held != null:
		held.visible = health != null and held_may_show()
	if _held_sprite != null:
		_held_sprite.visible = not far and _held_sprite.visible
	if is_instance_valid(_crest):
		_crest.visible = not far
	if far and protection_bubble != null:
		protection_bubble.sync(false)

## A thinned body's gun stops running its own per-frame hand and recoil too (it catches up when drawn again).
func _set_held_lod(thin: bool) -> void:
	if held != null and thin != _held_thin:
		_held_thin = thin
		held.set_ticking(not thin)

## The wall-run lean as drawn this frame, in degrees (positive leans left). For a check
## and for the frame-sequence render.
func wall_roll() -> float:
	return camera_motion.wall_roll() if camera_motion != null else 0.0

## Metres the eye moves away from a wall you run along (at the full wall-lean setting). 0.3 left the
## lens against the wall; this default clears it. Set [member wall_run_eye_shift_m] to change it.
const WALL_RUN_EYE_SHIFT_M := 0.55

## The wall-run eye shift in metres: configurable per player, 0 turns it off.
var wall_run_eye_shift_m := WALL_RUN_EYE_SHIFT_M

## This game's camera motion, at a setting of 1 (100%). Christian's pick, judged on rendered
## frame sequences (`tools/render_feel.sh landing strafe slide`, `render_wall_moves.sh`) and
## measured by `headless_feel`; docs/client.md has the reasoning for each number.
##
## - **Landing dip**: 6 cm at the deepest for a 16 m/s landing (a 5.8 m fall), nothing under
##   8 m/s, so a plain hop on flat ground (7.4 m/s) and a run of bunny hops dip nothing and a
##   drop off a ledge or a launch does. A 0.25 s recovery; a nod of 1 degree at the deepest.
## - **Strafe roll**: 1 degree at a 5.74 m/s strafe (the run), easing in and out at 8 a second;
##   1.5 more while sliding.
## - **Wall-run lean**: 3.5 degrees toward the wall (negative wall_run_roll) at 6 a second.
## - **Bound**: the three together never past 7 degrees.
## - **Widening**: none at or under the 5.74 m/s run, 4 degrees (vertical; about 5 at 4:3)
##   by 15 m/s, 2 more while sliding, 1 more on a wall; easing at 4 a second.
static func camera_motion_picks() -> GSFpsViewMotion:
	var m := GSFpsViewMotion.new()
	m.landing_dip = 0.06
	m.landing_reference_speed = 16.0
	m.landing_min_speed = 8.0
	m.landing_recovery = 0.25
	m.landing_pitch = 1.0
	m.strafe_roll = 1.0
	m.strafe_roll_reference = 5.74
	m.strafe_roll_response = 8.0
	m.slide_roll = 1.5
	m.wall_run_roll = -3.5
	m.wall_run_eye_shift = WALL_RUN_EYE_SHIFT_M
	m.wall_run_roll_response = 6.0
	m.roll_limit = 5.0
	m.fov_speed_gain = 4.0
	m.fov_speed_floor = 5.74
	m.fov_speed_reference = 15.0
	m.fov_response = 4.0
	m.slide_fov_gain = 2.0
	m.wall_run_fov_gain = 1.0
	return m

## Scales the camera motion from [method camera_motion_picks]: each argument 0 (off) to 2,
## 1 the pick. The player's `camera_*` settings, through `FcPresentation`; motion
## sickness is why each one goes to 0 on its own.
func set_camera_motion_scales(landing: float, strafe: float, wall: float, widen: float) -> void:
	if camera_motion == null:
		return
	camera_motion.apply_scales(camera_motion_picks(), landing, strafe, wall, widen)
	# wall_run_eye_shift_m is per player (main): it replaces the picks' shift after the shared scaling.
	camera_motion.wall_run_eye_shift = wall_run_eye_shift_m * clampf(wall, 0.0, 1.0)

## Holds a landing until the drawn eye reaches the floor ([method _kick_landing]).
##
## [b]The signal comes a tick early for the eye.[/b] It is emitted by the tick that lands, and
## the frames after it still draw between the tick before (in the air) and that one; kicked
## there, the dip added to the last of the fall and the eye dropped 21 cm in two frames at
## 144 Hz instead of 20, then stopped. Kicked when the drawn eye is down, the dip starts where
## the fall ends.
func _on_landed(impact: float) -> void:
	if camera_motion == null:
		return
	_landing_impact = maxf(_landing_impact, impact)
	_landing_tick = controller.state.tick

## The field-of-view fraction the sights give now (1 unaimed); the mouse look scales by it.
func aim_zoom() -> float:
	return _aim_fov_scale

## A remote player's selector switch, heard from their hand.
func mirror_mode_click() -> void:
	if not is_inside_tree() or mirror_weapon == &"":
		return
	if _mode_click_audio == null:
		_mode_click_audio = AudioStreamPlayer3D.new()
		_mode_click_audio.unit_size = 4.0
		_mode_click_audio.max_distance = 30.0
		add_child(_mode_click_audio)
	_mode_click_audio.stream = AwWeaponSound.stream(AwWeaponSound.mode_click_for(mirror_weapon))
	_mode_click_audio.play()

## Sets the horizontal field of view, converting to the vertical one Godot wants.
##
## The conversion is against 4:3 rather than against the window, which is the convention
## every game in this genre uses: a player who types 100 gets the same horizontal view on
## a 16:9 monitor and on an ultrawide, rather than a number that means something different
## on every screen.
func set_field_of_view(horizontal_fov_at_4_3: float) -> void:
	if camera == null:
		return
	var half := deg_to_rad(clampf(horizontal_fov_at_4_3, 40.0, 160.0) * 0.5)
	_base_fov = rad_to_deg(2.0 * atan(tan(half) * 3.0 / 4.0))
	camera.fov = _base_fov

## Gives this player a camera and something to look at it with. Client side, local
## player only.
##
## [b]The field of view is horizontal-at-4:3, converted.[/b] Godot's `Camera3D.fov` is
## vertical and fixed; Fatal Contact shooter's 100 is horizontal on a 4:3 frame and widens
## on a wider screen. Handing 100 straight to Godot gives about 133 at 16:9 and a
## player who cannot aim and cannot say why.
func attach_camera(horizontal_fov_at_4_3: float = 100.0) -> Camera3D:
	if camera != null:
		# Already attached, so the only thing that can have changed is the field of view --
		# and a player who moves that slider and sees nothing happen has a setting that is
		# stored and read by nobody, which is this family's most repeated bug.
		set_field_of_view(horizontal_fov_at_4_3)
		return camera

	camera = Camera3D.new()
	camera.name = "Camera"
	camera.current = true
	camera.near = 0.05
	camera.far = 512.0

	# Only a player with a camera has the motion cues; the landing reaches them from the
	# controller's signal, which is not emitted during a prediction replay.
	camera_motion = camera_motion_picks()
	if controller != null and not controller.landed.is_connected(_on_landed):
		controller.landed.connect(_on_landed)

	set_field_of_view(horizontal_fov_at_4_3)

	# Parented to the game rather than to this player, and positioned globally every
	# frame. A camera hanging off the body inherits the body's per-tick position, which
	# is the stepping `present` exists to remove.
	add_child(camera)

	return camera

## Draws [param next] in place of whatever this player is wearing. Client side.
##
## For a JOIN that re-describes somebody: the profile arrived after they were seated, or
## they changed. Nothing is rebuilt for the same document, a player whose body has not
## been built yet keeps the document for when it is, and null keeps what is drawn — the
## stock figure for anybody who never had one.
func rewear(next: GSAvatar) -> void:
	var before := avatar.digest() if avatar != null else ""
	avatar = next

	if next == null or body_mesh == null or before == next.digest():
		return

	rebuild_body()

func aim_direction() -> Vector3:
	return _command.aim_direction()

## The current cone half-angle, for a crosshair.
##
## Asks the tuning rather than the behaviour, because a crosshair is drawn every frame
## and a behaviour is only stepped on a tick. A weapon whose tuning is not ballistic
## has no cone to draw and gets zero.
func spread_degrees() -> float:
	var rules: Variant = arsenal.spread_rules
	if rules != null and rules.enabled:
		return arsenal.spread_now()

	var slot := arsenal.current()

	if slot == null or not (slot.def.tuning is GSWeaponBallistics):
		return 0.0

	var state := controller.state
	var b: GSWeaponBallistics = slot.def.tuning

	return b.spread_for(
		state.horizontal_speed(), not state.is_grounded(), state.is_crouched()
	)

func describe() -> Dictionary:
	return {
		"id": player_id,
		"name": display_name,
		"team": team,
		"mode": Mode.keys()[mode],
		"position": controller.state.position,
		"health": health.describe(),
		"arsenal": arsenal.describe(),
		"weapons": weapons.describe() if weapons != null else {},
		"blinded": blinded,
		"beacon": beacon,
	}

func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	out.append("%s (%d)  %s" % [display_name, player_id, "alive" if is_alive() else "dead"])
	out.append_array(health.describe_lines())
	out.append_array(arsenal.describe_lines())
	return out


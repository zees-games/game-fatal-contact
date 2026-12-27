@tool
extends "fc_player_figure.gd"

## A drawn body's held gun told what the snapshot says: the change-only gate ([method _tell_held] / [method _held_untold]), one
## kick per snapshot ([method _held_fired]), and the queue sending every remote gun through gs-sim's gate in one call a frame
## ([method _queue_held], [method _apply_queued_held]). Drawing only; fc_player_body.gd draws and places the gun.

const ShotRecoilTrace := preload("fc_shot_recoil_trace.gd")
## This body's rebuilt burst, made on its first shot ([method _held_fired]).
var _shot_recoil: ShotRecoilTrace = null


## A gun not told again this frame: only what the model's own switching may have shown is hidden.
func _held_untold(state: int) -> void:
	if ((state & 1) != 0 and held.hide_while_switching) or (state & 8) == 0:
		held.visible = false


## Tells the gun's hooks [param state] (switching | reloading << 1 | aiming << 2 | shown << 3) and [param charge].
func _tell_held(id: StringName, state: int, charge: float) -> void:
	_held_told_id = id
	held.on_switching((state & 1) != 0)
	# on_switching sets the model's own visible (hide_while_switching): it may hide the gun, never show one this hides.
	if (state & 8) == 0:
		held.visible = false
	# The hooks newer fc-weapons levels have, looked up once per gun in _hold_weapon.
	if (_held_hooks & HELD_RELOADING) != 0:
		held.call(&"on_reloading", (state & 2) != 0)  # perf-lint: allow dynamic_call a newer fc-weapons hook
	# Aiming is not replicated: only a body this client drives shoulders its gun for it (a shot does for all).
	if (_held_hooks & HELD_AIMING) != 0:
		held.call(&"on_aiming", (state & 4) != 0)  # perf-lint: allow dynamic_call a newer fc-weapons hook
	if (_held_hooks & HELD_CHARGE) != 0:
		held.call(&"on_charge", charge)  # perf-lint: allow dynamic_call a newer fc-weapons hook


## One kick however many uses the snapshot covered, the way `AwWeaponNet.apply` does: a burst's worth of recoil in one frame reads as the gun jumping.
func _held_fired(fired: int, kind: int) -> void:
	if fired <= 0 or not is_alive():
		return
	_q_fired.append(self)
	_q_fired_kinds.append(kind)
	_q_fired_counts.append(fired)
	_q_fired_frames.append(_flush_frames)
	if not _fire_later:
		flush_fired()


# One shot from script: with no gs-sim class only, else [method flush_fired] draws it.
func _held_fired_now(kind: int, fired: int) -> void:
	# The gun hangs under the figure's hand bone attachment, which follows the skeleton only at the next skeleton update:
	# brought to this frame's pose first, so the flash and tracer start at the muzzle drawn this frame.
	var mount := held.get_parent()
	var bone := mount.get_parent() as BoneAttachment3D if mount != null else null
	if bone != null:
		bone.on_skeleton_update()
	var recoil: Vector2 = WATCHED_RECOIL.get(kind, Vector2(0.6, 0.1))
	# The shot's line from the shooter's eye and view angles: a gun carried low (an SMG at the thigh) points at the
	# floor, and its barrel's line put the tracer and the flash's glow there (the judge's "floor glow").
	if (_held_hooks & HELD_SHOT_AIM) != 0:
		# ...and turned by the recoil the bullet followed: a burst held on target pulls the view under it.
		var aim := shot_turned(shot_aim(), fired)
		held.call(&"on_fired_at", recoil, kind, muzzle_position(), aim)  # perf-lint: allow dynamic_call a newer fc-weapons hook, once a shot
	else:
		held.on_fired(recoil, kind)


## [param aim] turned by this body's recoil burst in script: gs-sim asks for it when a script overrides a recoil hook.
func shot_turned(aim: Vector3, fired: int) -> Vector3:  # hot-script: hook a script's own recoil rules, asked by GSSimFiredQueue
	if _shot_recoil == null:
		_shot_recoil = ShotRecoilTrace.new()
	return _shot_recoil.turned(aim, held.equipped(), weapon_catalogue(), arsenal,
		controller.state if controller != null else null, fired)


## The recoil row of this body's gun [param id], asked by gs-sim when it may have changed ([method ShotRecoilTrace.load_row]).
func load_shot_row(id: StringName) -> PackedFloat64Array:
	return ShotRecoilTrace.load_row(id, weapon_catalogue(), arsenal, _fired_queue.stale)


## Starts this body's recoil burst over.
func clear_shot_burst() -> void:
	_shot_recoil = null
	if _fired_queue != null:
		_fired_queue.forget(self)


## Shots queued by [method _held_fired] while the bodies are presented, drawn by [method flush_fired].
static var _fire_later := false
static var _q_fired: Array[Node3D] = []
static var _q_fired_kinds := PackedInt64Array()
static var _q_fired_counts := PackedInt64Array()
## The [member _flush_frames] each queued shot was held at, so a late one is told from a fresh one.
static var _q_fired_frames := PackedInt64Array()
## Frames [method flush_fired] has run: what [member fire_max_wait] counts in.
static var _flush_frames := 0
## `cl_fire_budget_us`: microseconds a frame spends drawing other bodies' shots (flash, tracer, impact, report: about 0.2 to 0.6 ms each). A snapshot
## that covers many shooters would draw every one of them in the frame it arrived, a 20 to 30 ms frame among 8 ms ones (the p95 tail at 64 bots);
## the rest wait for the next frames, a remote tracer a frame or two late being unseen. 0 (the default) draws them all at once.
static var fire_budget_usec := 0
## `cl_fire_max_wait`: frames a held shot may wait; one that waited that long is drawn whatever the budget. 0 = no limit.
static var fire_max_wait := 4
## gs-sim's `GSSimFiredQueue`, null without it ([method load_fired_queue]).
static var _fired_queue: RefCounted = null
static var _fired_asked := false


static func load_fired_queue() -> void:
	_fired_asked = true
	if ClassDB.class_exists(&"GSSimFiredQueue") and GSAddonApi.build_level("gs_weapon") >= 54:
		_fired_queue = ClassDB.instantiate(&"GSSimFiredQueue")
		_fired_queue.configure(WATCHED_RECOIL, Vector2(0.6, 0.1), FcPlayerTunables.eye_height_m())


## Holds this frame's shots until [method flush_fired], after the figures are stepped.
static func open_fire_batch() -> void:
	_fire_later = true


## Draws the shots held since [method open_fire_batch], each from its gun as drawn this frame, oldest first, until
## [member fire_budget_usec] is spent; the rest stay held for the next frame (a shot held [member fire_max_wait] frames is drawn
## regardless).
static func flush_fired() -> void:
	_fire_later = false
	_flush_frames += 1
	if _q_fired.is_empty():
		return
	if not _fired_asked:
		load_fired_queue()
	var started := Time.get_ticks_usec()
	var done := 0
	if _fired_queue != null:
		done = _fired_queue.flush(_q_fired, _q_fired_kinds, _q_fired_counts, _q_fired_frames, _flush_frames, fire_budget_usec, fire_max_wait)
	# Without gs-sim's class (a plain web page carries no library).
	while _fired_queue == null and done < _q_fired.size():
		if fire_budget_usec > 0 and done > 0 and Time.get_ticks_usec() - started >= fire_budget_usec \
				and (fire_max_wait <= 0 or _flush_frames - _q_fired_frames[done] < fire_max_wait):
			break
		var body = _q_fired[done]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if is_instance_valid(body) and body.held != null and body.is_alive():
			body._held_fired_now(int(_q_fired_kinds[done]), int(_q_fired_counts[done]))
		done += 1
	_q_fired = _q_fired.slice(done)
	_q_fired_kinds = _q_fired_kinds.slice(done)
	_q_fired_counts = _q_fired_counts.slice(done)
	_q_fired_frames = _q_fired_frames.slice(done)
	FcFrameProbe.add(&"r_held_fired", started)


## The unit direction this body's view angles look along (degrees, as [method GSWeaponCommand.aim_direction] reads them):
## a remote body's command is not sent, its state's angles are.
func shot_aim() -> Vector3:
	if controller == null:
		return Vector3.ZERO
	var yaw := deg_to_rad(controller.state.yaw)
	var pitch := deg_to_rad(controller.state.pitch)
	return Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)).normalized()


## [member _held_hooks] bits: the held gun has on_reloading, on_aiming, on_charge, on_fired_at (newer fc-weapons levels).
const HELD_RELOADING := 1
const HELD_AIMING := 2
const HELD_CHARGE := 4
const HELD_SHOT_AIM := 8
var _held_hooks := 0

## The guns queued for this frame's one native gate call ([method _apply_queued_held]), written by index and kept sized.
static var _q_held: Array[Node3D] = []
static var _q_held_ids := PackedInt64Array()
static var _q_held_charges := PackedFloat64Array()
## Three per body: flags (1 remote, 2 the same gun, 4 its hands are read every frame), state, fire sequence.
static var _q_held_rows := PackedInt64Array()
static var _q_held_n := 0
## Whether the native gate holds this body's gun state (the script members are stale until [method _held_take_back]).
var _held_native := false
## The kill view draws this gun ([method FcPlayer.replay_gun]): the live state leaves it alone.
var replaying_gun := false
## This frame's queued gun, applied by [method _apply_held].
var _hq_id: StringName = &""
var _hq_state := 0
var _hq_kind := 0
var _hq_alive := false
var _hq_charge := 0.0
## The script gate's answer, kept only with [member render_parity].
var _hq_expect := 0


func _notification(what: int) -> void:
	# The native gate keeps a body's gun until told: a freed body is forgotten there.
	if what == NOTIFICATION_PREDELETE and _held_native and _render != null:
		_render.forget(get_instance_id())


## Queues this remote body's gun for the one native gate call of [method close_render_batch]; the gate keeps what the
## gun was told, seeded from the script's members when it takes the body over.
func _queue_held(id: StringName, state: int, seq: int, kind: int, charge: float, alive: bool) -> void:
	if not _held_native:
		_render.held_seed(get_instance_id(), _held_told, _held_told_state, _held_told_charge, _seen_fire_seq)
		_held_native = true
	var same: bool = id == _held_told_id and held.equipped() == id
	if render_parity:
		# The script's gate on the script's members, which then follow the native one.
		_held_told += 1
		var tell: bool = not (_held_told < HELD_RETELL and state == _held_told_state and charge == _held_told_charge and same)
		if tell:
			_held_told = 0
			_held_told_state = state
			_held_told_charge = charge
		var fired := AwWeaponNet.uses_between(_seen_fire_seq, seq)
		_seen_fire_seq = seq
		_hq_expect = (fired << 1) | int(tell)
	_hq_id = id
	_hq_state = state
	_hq_kind = kind
	_hq_alive = alive
	_hq_charge = charge
	var i := _q_held_n
	_q_held_n += 1
	if _q_held.size() < _q_held_n:
		_q_held.resize(_q_held_n)
	# The packed arrays are cut to the frame's count when sent, so they grow on their own.
	if _q_held_ids.size() < _q_held_n:
		_q_held_ids.resize(_q_held_n)
		_q_held_charges.resize(_q_held_n)
		_q_held_rows.resize(_q_held_n * 3)
	_q_held[i] = self
	_q_held_ids[i] = get_instance_id()
	_q_held_charges[i] = charge
	_q_held_rows[i * 3] = 1 | (int(same) << 1) | (int(weapons != null and not mirrored) << 2)
	_q_held_rows[i * 3 + 1] = state
	_q_held_rows[i * 3 + 2] = seq


## What the native gate answered for this body's gun ([param code]: shots fired << 1 | told again).
func _apply_held(code: int) -> void:
	if render_parity and not _parity_count(&"r_held", code == _hq_expect):
		GSLog.warn(RENDER_PARITY_CHANNEL, "render parity r_held", {"body": str(name), "native": code, "script": _hq_expect})  # perf-lint: allow all a render parity mismatch only
	if (code & 1) != 0:
		_tell_held(_hq_id, _hq_state, _hq_charge)
	else:
		_held_untold(_hq_state)
	_present_inspect(_hq_alive)
	_held_fired(code >> 1, _hq_kind)


## The script path takes this body's gun back from the native gate: its members become what the gate kept.
func _held_take_back() -> void:
	_held_native = false
	if _render == null:
		return
	var slot: PackedFloat64Array = _render.held_slot(get_instance_id())
	if slot.size() == 4:
		_held_told = int(slot[0])
		_held_told_state = int(slot[1])
		_held_told_charge = slot[2]
		_seen_fire_seq = int(slot[3])


## Runs every queued gun through the native gate in one call and applies each answer. A wrong-sized answer (an error the
## extension already printed) tells every gun again and counts no shot.
static func _apply_queued_held() -> void:
	var n := _q_held_n
	if n == 0:
		return
	_q_held_n = 0
	if _q_held_ids.size() != n:
		_q_held_ids.resize(n)
		_q_held_charges.resize(n)
		_q_held_rows.resize(n * 3)
	if _batch_due:
		_apply_due_held(n)
		return
	var codes: PackedInt64Array = _render.held(_q_held_ids, _q_held_rows, _q_held_charges, HELD_RETELL, AwWeaponNet.FIRE_SEQ_WRAP)
	var native := codes.size() == n
	for i in n:
		var body = _q_held[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		_q_held[i] = null
		if is_instance_valid(body) and body.held != null:
			body._apply_held(codes[i] if native else 1)


## [method _apply_queued_held] with a library that lists only the guns with work: two per gun, its index and its code.
static func _apply_due_held(n: int) -> void:
	var due: PackedInt64Array = _render.held_due(_q_held_ids, _q_held_rows, _q_held_charges, HELD_RETELL, AwWeaponNet.FIRE_SEQ_WRAP)
	var native := due.size() % 2 == 0
	var listed := due.size() >> 1 if native else n
	var next := 0
	for k in listed:
		var i := due[k * 2] if native else k
		if render_parity:
			_count_unlisted_held(next, i)
			next = i + 1
		var body = _q_held[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if is_instance_valid(body) and body.held != null:
			body._apply_held(due[k * 2 + 1] if native else 1)
	if render_parity:
		_count_unlisted_held(next, n)
	_q_held.fill(null)


## Render parity for the guns [param from] up to [param to] the native gate left out: the script had nothing to do either.
static func _count_unlisted_held(from: int, to: int) -> void:
	for i in range(from, to):
		var body = _q_held[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if is_instance_valid(body) and body.held != null and not _parity_count(&"r_held", body._hq_expect == 0):
			GSLog.warn(RENDER_PARITY_CHANNEL, "render parity r_held", {"body": str(body.name), "native": "left out", "script": body._hq_expect})  # perf-lint: allow all a render parity mismatch only


## Turns the held gun through the first-person inspect playing on this client's hands (fc-weapons API 42), so the
## third-person view and the lab's outside cameras see the gun looked over. Not replicated, like aiming: only a
## body this client drives has a view model to read, and a fraction not told again lets the held gun go.
func _present_inspect(alive: bool) -> void:
	if mirrored or weapons == null or not alive:
		return
	# fc-weapons 42 (AwWorldModel.on_inspect) is below the floor in requires.floor.json.
	var hands := weapons.view_model()
	if hands != null:
		held.on_inspect(hands.inspect_fraction())


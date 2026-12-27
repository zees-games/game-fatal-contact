extends "fc_client_frame_presentation.gd"

const FcHeldRelease := preload("fc_held_release.gd")
const FcThermalHud := preload("fc_thermal_hud.gd")
const FcLockHud := preload("fc_lock_hud.gd")

# hot-script: the frame's orchestration; the added call hands over one flag and returns unless a replay starts or ends.
func _present_frame(delta: float) -> void:
	if net != null and not _offline:
		# Every frame: remote players otherwise step at the snapshot rate.
		var t := Time.get_ticks_usec()
		var replays := bridge.probe_replays_before() if bridge != null else -1
		if bridge != null:
			bridge.draw_frame()
		else:
			net.interpolate_frame()
		if bridge != null:
			bridge.probe_replays_after(replays)
		FcFrameProbe.add(&"interpolate", t)

	# Where every speaker is, so a proximity voice comes from the player who said it.
	if extras != null:
		extras.pump_voice(delta)

	_ease_view_turn(delta)
	_fold_look()
	_fold_correction()
	_fold_alpha()

	# Your own body when you look down: the player's setting, else the server's mp_fp_body.
	if player != null and game != null and player.controller != null:
		player.present_own_body(own_body_mode(),
			(player.view_now as Vector2).x if player.view_now != null else player.controller.state.yaw)

	_face_a_respawn()
	_present_sprite_view()

	if presentation != null:
		# Neither gs-audio nor gs-fx ticks itself: `_process` stops while paused.
		var eye := camera_position()
		var forward := Vector3.FORWARD
		if player != null and player.camera != null:
			forward = -player.camera.global_transform.basis.z
		var t_pres := Time.get_ticks_usec()
		presentation.present(delta, eye, forward)
		_apply_shake()
		_apply_aim_sway(delta)
		FcFrameProbe.add(&"c_presentation", t_pres)
		if platform != null and platform.slide_sounds != null and presentation.steps != null:
			presentation.steps.surf_rules = platform.slide_sounds.get(&"surf_rules")
		var t_walk := Time.get_ticks_usec()
		if presentation.walkers_due(game.get_instance_id(), game.roster_generation()):
			presentation.keep_walkers(game.players())
		FcFrameProbe.add(&"c_walkers", t_walk)
		_present_roof(delta, eye)

	_report_position(delta)

	if game == null:
		return

	if bridge != null:
		bridge.unsent.replay((killview != null and killview.is_active()) or (killcam != null and killcam.is_playing()))
	_present_bodies(delta)

	var t_flash := Time.get_ticks_usec()
	_present_flashlights()
	FcFrameProbe.add(&"c_flashlights", t_flash)
	var t_rest := Time.get_ticks_usec()
	_present_frame_rest()
	FcFrameProbe.add(&"c_rest", t_rest)


## Presents every body: the remote ones judged from the viewer's camera in one native pass (or per body in script).
# hot-script: the frame's orchestration; the added call returns early until something changes.
func _present_bodies(delta: float) -> void:
	var t := Time.get_ticks_usec()
	# The camera the viewer sees through (a spectator's or the death view's too), so that no
	# body is thinned out in front of it. None: everything is drawn in full.
	var view_cam := get_viewport().get_camera_3d()
	# Sub-spans of `bodies` outside the per-body presents (b_*), only in a recording (FcFrameProbe.fine), so the
	# crowd passes around the r_* laps are named too.
	var lap := FcFrameProbe.lap_start()
	var frustum: Array = view_cam.get_frustum() if view_cam != null and FcPlayer.present_lod_enabled and FcPlayer.lod_frustum else []
	# The sides' own bodies (fc_team_bodies.gd): followed here, worn by whoever changed side.
	FcTeamBodies.follow(game)
	var bodies := game.players()
	FcPlayer.set_lod_crowd(bodies.size())
	# Read once, with the frustum above, not per body: every body is judged from the same eye this frame.
	var view_eye := view_cam.global_position if view_cam != null else Vector3.ZERO
	var view_forward := -view_cam.global_transform.basis.z if view_cam != null else Vector3.FORWARD
	lap = FcFrameProbe.lap(&"b_setup", lap)
	var codes := FcPlayer.classify_crowd(bodies, view_eye, view_forward, frustum) if view_cam != null else PackedInt32Array()
	lap = FcFrameProbe.lap(&"b_classify", lap)
	FcBodyGlow.sync_team(bodies, FcPlayer._crowd_lod)
	var coded := codes.size() == bodies.size()
	# Every figure stepped below is stepped at the close, all in one batch (cl_figure_batch).
	FcPlayer.open_figure_batch()
	FcPlayer.open_fire_batch()
	# Every remote body's gun and figure numbers go to gs-sim at the close (cl_native_r_*), before the figures step; the name tags
	# follow in one call of their own.
	FcPlayer.open_render_batch()
	if coded:
		FcPlayer.follow_team_bodies(bodies)
		lap = FcFrameProbe.lap(&"b_team", lap)
		if FcPlayer.present_crowd(bodies, delta, view_eye):
			lap = FcFrameProbe.lap_start()
			FcPlayer.close_render_batch()
			FcPlayer.step_name_tags(view_cam, delta)
			var fig := Time.get_ticks_usec() if FcFrameProbe.fine else 0
			FcPlayer.close_figure_batch()
			FcPlayer.flush_fired()
			if fig != 0: FcFrameProbe.lap(&"b_animate", fig)
			FcFrameProbe.lap(&"b_figures", lap)
			FcFrameProbe.add(&"bodies", t)
			return
	else:
		FcPlayer.forget_crowd()
	for at in bodies.size():
		var body := bodies[at]
		if not coded: body.follow_team_body()
		if coded:
			body.present_lod_coded(delta, codes[at], view_eye)
		elif view_cam != null:
			body.present_lod(delta, view_eye, view_forward, frustum)
		else:
			body.present(delta)
	FcPlayer.close_render_batch()
	FcPlayer.step_name_tags(view_cam, delta)
	FcPlayer.close_figure_batch()
	FcPlayer.flush_fired()
	FcFrameProbe.add(&"bodies", t)


## A position report once a second: the only way to see where a browser client thinks it is.
func _report_position(delta: float) -> void:
	_report_timer += delta

	if _report_timer >= 1.0 and player != null:
		_report_timer = 0.0
		var st := player.controller.state
		GSLog.debug(CHANNEL, "where the local player is", {
			"position": st.position,
			"node": player.global_position,
			"camera": camera_position(),
			"yaw": st.yaw,
			"pitch": st.pitch,
			"grounded": st.is_grounded(),
			"predicted": _is_predicted(),
		})

## The rig [method _present_roof] last probed for [code]shot_fx[/code] (older rigs lack it), and the answer.
var _shot_rig_probed: Object = null
var _shot_rig_has_fx := false

var _shot_body_trace: Callable

## Where a drawn shot from [param eye] along [param dir] meets a player within [param reach]: the nearest other live
## player's hit zones (FcPlayer.shot_fx_trace), as {position, normal, collider}, or empty. The spark ray's body judge.
func shot_body_trace(eye: Vector3, dir: Vector3, reach: float) -> Dictionary:  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	var best := {}  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	var best_d := reach
	if game == null:
		return best
	best_d = _shot_world_reach(eye, dir, reach)
	for p: FcPlayer in game.players():
		# A spawn-protected body takes no hit (the server answers "invulnerable"): no flesh is drawn on it.
		if p == player or not is_instance_valid(p) or not p.is_alive() or p.invulnerable_view or p.unsent:
			continue
		var at: Dictionary = p.shot_fx_trace(eye, dir, best_d)  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
		if not at.has("position"):
			continue
		var d := eye.distance_to(at["position"])
		if d <= best_d:
			best_d = d
			best = {"position": at["position"], "normal": at["normal"], "collider": p}  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	return best


## How far a drawn shot from [param eye] along [param dir] travels before the level stops it, by the server's own trace (`combat.trace`,
## FcMap.shot_trace) out to the weapon's range, not the spark ray's physics reach [param reach]. The two disagree at a box's edge: a sniper shot 1 mm
## inside the corner of a physics box 25 m out drew a miss on a still bot the server's flat trace let it hit (headless_hitreg_hosted_gd tap 4).
func _shot_world_reach(eye: Vector3, dir: Vector3, reach: float) -> float:
	var trace: Object = game.combat.trace if game.combat != null else null
	if trace == null or not trace.has_method(&"_world_ray"):  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
		return reach
	var full := reach
	var arsenal: Object = player.arsenal if player != null and is_instance_valid(player) else null
	var slot: Object = arsenal.call(&"current") if arsenal != null and arsenal.has_method(&"current") else null  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	var def: Object = slot.get(&"def") if slot != null else null  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	var tuning: Object = def.get(&"tuning") if def != null else null  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	if tuning != null and &"max_range" in tuning:
		full = maxf(reach, float(tuning.get(&"max_range")))  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	# The world-only half of GSTrace.ray, as GSTrace.line_of_sight asks it: no hitboxes, no ray observer.
	var wall: Object = trace.call(&"_world_ray", eye, dir, full)  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	if wall != null and bool(wall.call(&"ok")):  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
		return float(wall.get(&"distance"))  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	return full

## The roof the world's physics layout names, for the name tags, the roof sounds and the shot effects.
func _present_roof(delta: float, eye: Vector3) -> void:
	var stack_now := game.player_stack
	if stack_now != null and stack_now.physics != null and stack_now.physics.layout != null:
		if _roof_layout != stack_now.physics.layout:
			_roof_layout = stack_now.physics.layout
			_roof_mask = _roof_layout.mask_of([&"world"])
			_tag_mask = _roof_layout.mask_of([&"world", &"prop"])
		sync_name_tags(_tag_mask)
		presentation.follow_roof(delta, eye, get_viewport().world_3d.direct_space_state, _roof_mask)
		var shot_rig: Object = player.weapons if player != null else null
		if shot_rig != _shot_rig_probed:
			# The has_method probe runs once per rig, not every frame.
			_shot_rig_probed = shot_rig
			_shot_rig_has_fx = shot_rig != null and is_instance_valid(shot_rig) and shot_rig.has_method(&"shot_fx")
		if _shot_rig_has_fx and is_instance_valid(shot_rig):
			var shot_fx: Object = shot_rig.call(&"shot_fx")
			if shot_fx != null:
				shot_fx.set(&"roof", presentation.shot_roof)
	_judge_shot_bodies()


## fc-weapons 51: the shot effects' sparks land on the server's hit zones, not a capsule (a remote player has none here).
## Older fc-weapons have no body_trace: their ray keeps its full mask, since the capsule is then the only body it can meet.
func _judge_shot_bodies() -> void:
	var shot_rig: Object = player.weapons if player != null else null
	if shot_rig == null or not is_instance_valid(shot_rig) or not shot_rig.has_method(&"shot_fx"):  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
		return
	var shot_fx: Object = shot_rig.call(&"shot_fx")  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	if not _shot_body_trace.is_valid():
		_shot_body_trace = shot_body_trace
	if shot_fx == null or not &"body_trace" in shot_fx:
		return
	shot_fx.set(&"body_trace", _shot_body_trace)  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	# The server's shot trace is the level only (FcMap.shot_trace): a drawn shot stopped by a gib, a pickup or a toy
	# mirror on another layer drew a miss on a body the server hit. Only with body_trace: a world-only ray without it
	# meets no body at all (fc-weapons 48 drew 0 of 16 aimed taps on the target, headless_hitreg_hosted).
	if _roof_mask != 0:
		shot_fx.set(&"collision_mask", _roof_mask)  # perf-lint: allow all hitreg probe: runs once per fired shot on the client, not per frame; fc-weapons nodes are untyped addon objects
	_draw_past_the_sky(shot_fx)


var _sky_drawn := false
var _sky_wait := 0

## Tracers and sparks pass the sky walls while an aircraft is out of the box: the player's own every call, the other
## bodies' when that changes and now and then after (a body armed since).
# hot-script: client frame, not tick: engine property writes on the local gun's effect node with nothing to compute (no aircraft map: one null check); the other bodies at most twice a second
func _draw_past_the_sky(own: Object) -> void:
	var vehicles: Node = game.vehicles if game != null else null
	if vehicles == null:
		return
	vehicles.draws_pass(own)  # perf-lint: allow all one array lookup while an aircraft map is up; draws_pass returns at once elsewhere
	_sky_wait -= 1
	var open: bool = vehicles.sky_open
	if open == _sky_drawn and (not open or _sky_wait > 0):
		return
	_sky_drawn = open
	_sky_wait = 30
	for other: FcPlayer in game.players():
		if other == player or not is_instance_valid(other):
			continue
		# A remote gun's effects are its world model's, a node of its own under the body.
		vehicles.draws_pass(other.find_child("ShotFx", true, false))  # perf-lint: allow all at most twice a second, and only while the sky is open


func _process(delta: float) -> void:
	var t := Time.get_ticks_usec()
	# Frames that run their whole step cap and still drop owed ticks: shed cosmetic work (FcTickBudget.shed).
	if _offline and _tick_budget != null and _frame_at_usec > 0:
		FcTickBudget.shed_now = _tick_budget.note_frame((t - _frame_at_usec) / 1000000.0, 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0), Engine.max_physics_steps_per_frame)
	elif FcTickBudget.shed_slow_frames and _tick_budget != null and _frame_at_usec > 0:
		FcTickBudget.shed_now = _tick_budget.note_slow_frame((t - _frame_at_usec) / 1000000.0, 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0))
	else:
		FcTickBudget.shed_now = 0.0
	_frame_at_usec = t
	if hud != null:
		hud.overlay_open = _menu_open()
	if _touch != null:
		_touch.sync(_menu_open() or presentation != null and presentation.swallows_input(), _gun_in_hand())
	if game != null and game.knives != null:
		game.knives.bind_view(ragdolls, presentation.blood if presentation != null else null)
	_present_frame(delta)
	FcFrameProbe.add(&"present", t)
	_watch_draw()
	FcFrameProbe.frame(delta, _probe_extra)

## The free-roam key: into a free camera while spectating, and back onto a player from it.
## A line when the server has roaming off (`mp_freeroam 0`) or a restricted camera
## (`mp_forcecamera`). Local: this game's client manager is authoritative over its own camera.
func toggle_roam() -> void:
	if game == null or game.spectate == null or player == null:
		return
	var id := player.player_id
	if not game.spectate.is_spectating(str(id)):
		return
	var res := game.spectate.toggle_roam(str(id))
	if not res.ok:
		if hud != null:
			hud.notice("Free roam is off on this server.")
		return
	_free_cam = null
	_roam_look = Vector2.ZERO

## The carried slot [param step] places along from the one in hand, wrapping. For the
## wheel. 0 when there is nothing else to go to.
func _cycled_slot(step: int) -> int:
	if player == null or player.arsenal == null:
		return 0

	var carried := player.arsenal.slots()

	if carried.size() < 2:
		return 0

	var at := carried.find(player.arsenal.current_slot())
	return carried[posmod(at + step, carried.size())]

## The touch NEXT button: the carried slot after the one in hand.
func touch_next_weapon() -> void:
	_wanted_slot = _cycled_slot(1)

## Whether auto-fire and aim assist may act: alive, playing, and the pointer is the aim.
func touch_live() -> bool:
	return player != null and player.is_alive() and mouse_drives_view() and not is_roaming() and not _watching_other()

func _gun_in_hand() -> GSWeaponDef:
	return player.arsenal.current_def() if player != null and player.arsenal != null else null

## Alt-tabbing away leaves a captured pointer on a window nobody is looking at; give the cursor
## back and ask for a click on return, which also re-arms browser pointer lock.
func _exit_tree() -> void:
	super()
	_drain_model_reads()
	preload("fc_early_reads.gd").drop()
	FcTickBudget.shed_now = 0.0
	if _local_team_menu != null:
		_local_team_menu.release()
		_local_team_menu = null

func _notification(what: int) -> void:
	if what != NOTIFICATION_APPLICATION_FOCUS_OUT and what != NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		return

	FcHeldRelease.release_all(_sampler, presentation)

	if player == null or _menu_open() or not mouse_drives_view():
		return

	_awaiting_click = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	if hud != null:
		hud.notice("Click to play")

## Asks the server for a switch (the bit is held a few ticks) and shows it here at once.
func switch_flashlight() -> void:
	if _watching_other():
		return
	_flash_ticks = _flash_hold_ticks()
	_flash_msec = Time.get_ticks_msec()
	if flash != null and is_instance_valid(flash):
		var _asked := flash.toggle()

## Plays the inspect clip on the gun in hand (the Inspect key). Only the local view model moves:
## nothing goes to the server. False while aiming, reloading, switching or already inspecting.
func inspect_weapon() -> bool:
	if _watching_other() or player == null or not player.is_alive() or view_model == null:
		return false
	return view_model.inspect()

## Steps the scope in hand to its next zoom level (the Scope zoom key, or the wheel while scoped); the level, or -1 off a scope.
## Only the local view model changes: nothing goes to the server.
# hot-script: runs on a key press
func cycle_scope_zoom() -> int:
	if _watching_other() or player == null or not player.is_alive() or view_model == null or not view_model.has_method(&"cycle_zoom"):
		return -1
	# A canted sight or a flip-down magnifier steps without a scope up (fc_weapons API 105).
	var sights := view_model.has_method(&"can_cycle_sight") and view_model.can_cycle_sight()  # perf-lint: allow dynamic_call an older fc_weapons has no canted sight
	return view_model.cycle_zoom() if _scoped() or sights else -1

func _scoped() -> bool:
	return view_model != null and view_model.has_method(&"is_scoped") and view_model.is_scoped()

## The thermal sight's picture goes over the scope's picture (the lens is HUD too) and under the rest of the HUD.
func _build_interface() -> void:
	super()
	var thermal := FcThermalHud.new()
	thermal.client = self
	thermal.hud = hud
	hud.add_child(thermal)
	hud.move_child(thermal, hud.scope.get_index() + 1)
	var lock := FcLockHud.new()
	lock.client = self
	lock.hud = hud
	hud.add_child(lock)

## Whether [param event] is on [param action], pressed or released. False for an action the
## InputMap does not have, which `InputEvent.is_action` reports as an error.
static func _is(event: InputEvent, action: StringName) -> bool:
	return InputMap.has_action(action) and event.is_action(action)

## Ahead of the GUI and the console, so nothing can consume the event that shows Shift is up.
func _input(event: InputEvent) -> void:
	FcHeldRelease.heal_shift(event, _sampler, presentation)

func _unhandled_input(event: InputEvent) -> void:
	# [b]The console first, and before the click that captures the mouse.[/b] Without it, a click
	# inside an open console grabs pointer lock and the next keystroke goes to movement.
	if presentation != null and presentation.swallows_input():
		return

	# Before the `player == null` guard, deliberately. A browser player clicks while
	# the world is still loading more often than not, and a click swallowed for want of
	# a player is a click that never captures anything — after which the only
	# affordance the game offers is one it has already ignored.
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and not _menu_open():
			_awaiting_click = false
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

			if hud != null:
				hud.notice("")

			return

	# The menu is up: every key is its own (gs-menu closes on Escape), and nothing below
	# may act on the world behind it.
	if _menu_open():
		return

	if event.is_action_pressed(&"ui_cancel"):
		# Escape RELEASES and does not toggle. Escape is how a browser itself exits
		# pointer lock, and it then refuses to re-enter for about a second — so a
		# toggle bound to it silently does nothing every other press on the web. One
		# key that releases and one gesture that captures is the same contract on
		# every platform.
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			if hud != null:
				hud.notice("Click to play. Escape again for the menu.")
		elif game_menu != null:
			game_menu.open()
		return

	if player == null or _skip_death_watch(event):
		return

	# gs-mobile's overlay forwards every touch to the sampler itself; with the overlay off, a touch moves nothing.
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		return

	if event is InputEventMouseMotion:
		if mouse_drives_view() and (_touch == null or not _touch.takes(event)):
			if is_roaming():
				# The free camera turns on the mouse, and the dead body's view stays put.
				_roam_look += (event as InputEventMouseMotion).relative
			elif _sampler != null:
				_sampler.handle_event(event)
		return

	# A talk key's release is read wherever the pointer is: push to talk may be on a mouse
	# button, and a release dropped below is a microphone that never closes.
	if _is(event, FcBindings.VOICE) and not event.is_pressed():
		if extras != null:
			extras.set_talking(false)
		return

	# A mouse button reaching here with the pointer released is aimed at a menu or at
	# "Click to play" (the click that captures returned above); it acts on nothing.
	if event is InputEventMouseButton and not mouse_drives_view():
		return

	if not (event is InputEventKey or event is InputEventMouseButton):
		return

	if event is InputEventKey and event.is_echo():
		return

	# Every key below is read through its action in `FcBindings`, so the Controls page
	# moves it. Push to talk first, BEFORE the "is this a press" filter, because a talk key
	# needs the release as much as the press: a key whose release nobody reads is a
	# microphone that never closes.
	if _is(event, FcBindings.VOICE):
		if extras != null:
			extras.set_talking(event.is_pressed())
		return

	if not event.is_pressed():
		return

	_press_action(event)

## A key or button press read through its action in `FcBindings`: the prop tool, the lamp, the views and the slots.
func _press_action(event: InputEvent) -> void:
	# The use key is read by polling once a tick; a short tap is kept up for USE_LATCH_TICKS so it cannot fall between two polls.
	if _is(event, FcBindings.USE):
		_use_ticks = USE_LATCH_TICKS
	# In a mode where players use props the Launch key is the prop tool's grab and the Bash
	# key its freeze (the launch moves to its own key, `launch_action`).
	if props_on_e() and _is(event, FcBindings.LAUNCH):
		# Grab, or let go of what is already held. One key for both, because a player who
		# has to remember which of two keys they pressed last is a player holding a crate
		# they cannot put down.
		_ask_prop(
			FcEvents.PropAct.RELEASE if _holding
			else FcEvents.PropAct.GRAB
		)
		_holding = not _holding
		return
	if InputMap.has_action(FcBindings.ATTACH) and event.is_action_pressed(FcBindings.ATTACH):
		var _opened := open_attachments()
		return
	if InputMap.has_action(FcBindings.INSPECT) and event.is_action_pressed(FcBindings.INSPECT):
		var _looked := inspect_weapon()
		return
	if InputMap.has_action(FcBindings.FLASHLIGHT) and event.is_action_pressed(FcBindings.FLASHLIGHT):
		switch_flashlight()
		return
	if props_on_e() and _is(event, FcBindings.BASH):
		_ask_prop(FcEvents.PropAct.FREEZE)
		return
	if _is(event, FcBindings.PUNT):
		_ask_prop(FcEvents.PropAct.PUNT)
		_holding = false
		return
	if _is(event, FcBindings.VIEW):
		toggle_view()
		return
	if _is(event, FcBindings.ROAM):
		toggle_roam()
		return

	# The slots: requested through the COMMAND, never by calling the arsenal directly. A
	# client that switched its own weapon would be predicting a switch the server never
	# simulated, and the next snapshot would take it back. Five keys for the pack's five
	# slots: melee, sidearm, primary, heavy, throwable.
	for i in range(FcBindings.SLOTS.size()):
		if _is(event, FcBindings.SLOTS[i]):
			_wanted_slot = i + 1
			return
	if _is(event, FcBindings.QUICK_NADE) and event.is_pressed():
		if player != null and player.is_alive():
			_quick_nade.press(player.arsenal, _last_slot)
		return
	# The zoom key, and the wheel while scoped (a client-side view change, like inspect): the next zoom level.
	if _is(event, FcBindings.SCOPE_ZOOM) and event.is_pressed():
		var _l := cycle_scope_zoom()
		return
	if (_is(event, FcBindings.WEAPON_PREVIOUS) or _is(event, FcBindings.WEAPON_NEXT)) and event.is_pressed() and _scoped():
		var _w := cycle_scope_zoom()
		return
	# The wheel walks the carried slots, by the same request.
	if _is(event, FcBindings.WEAPON_PREVIOUS):
		_wanted_slot = _cycled_slot(-1)
	elif _is(event, FcBindings.WEAPON_NEXT):
		_wanted_slot = _cycled_slot(1)
	elif _is(event, FcBindings.WEAPON_LAST):
		# The last weapon, which is the switch players make most.
		_wanted_slot = _last_slot


## Where this client thinks it is, as one line. What the console's `where` prints.
func describe_position() -> PackedStringArray:
	if player == null:
		return PackedStringArray(["no local player yet"])
	var st := player.controller.state
	return PackedStringArray([
		"position %s" % st.position,
		"node     %s" % player.global_position,
		"camera   %s" % camera_position(),
		"yaw %.1f  pitch %.1f  grounded %s" % [st.yaw, st.pitch, st.grounded],
	])

func describe() -> Dictionary:
	return {
		"offline": _offline,
		"player": player.player_id if player != null else -1,
		"watching": _watch_id,
		"bots": _bots.size(),
		"net": bridge.describe() if bridge != null else "none",
	}


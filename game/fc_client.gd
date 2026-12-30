extends "fc_client_frame_presentation.gd"

const FcHeldRelease := preload("fc_held_release.gd")
const FcThermalHud := preload("fc_thermal_hud.gd")
const FcLockHud := preload("fc_lock_hud.gd")

const FcPlayerFigure := preload("fc_player_figure.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")

## The frame and the tick of this client (gs-sim): everything `_process` and `_physics_process` do.
var _loop: Object = _make_loop()


## Hands the loop the scripts and constants it reads. A script of a developer's own extends this one and still replaces
## what it may (own_body_mode, _read_fire, _face_a_respawn, camera_position, is_roaming, props_on_e...): the loop asks it by name.
static func _make_loop() -> Object:
	var loop := FcSideLoops.make_native(&"GSSimFcClientLoop", &"frame")
	if loop != null:
		loop.setup({
			"probe": FcFrameProbe, "cost": GSFrameCost, "budget": FcTickBudget, "bots": FcBots, "player": FcPlayer,
			"bot_threads": FcBotThreads, "bot_spacing": FcBotSpacing,
			"figure": FcPlayerFigure, "shot_class": FcWeaponCommand, "team_bodies": FcTeamBodies, "icons": FcWeaponIcons,
			"sprite": FcSpriteWeapon, "vehicles": FcVehicleFollow, "glow": FcBodyGlow, "presentation": FcPresentation,
			"move_command": GSFpsCommand, "fire_command": GSWeaponCommand, "tag_rules": TagRules,
			"tunables": FcPlayerTunables, "weapon_ids": AwWeaponIds, "own_body_key": GSOwnBodySetting.KEY,
			"own_body_default": GSOwnBodySetting.DEFAULT, "dash": FcBindings.DASH, "launch": FcBindings.LAUNCH,
			"launch_props": FcBindings.LAUNCH_PROPS, "match_end": GSMatch.State.MATCH_END, "face_reach": SPAWN_FACE_REACH,
			"glow_ready": GSAddonApi.build_level("gs_ui") >= FcBodyGlow.GLOW_LEVEL,
		})
	return loop


## A position report: the only way to see where a browser client thinks it is.
# hot-script: hook once a second
func _report_position() -> void:
	if player == null:
		return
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

## The spark ray's body judge (AwShotFx.body_trace): where a drawn shot from [param eye] along [param dir] meets a
## player within [param reach], as {position, normal, collider}, or empty.
# native-twin: GSSimFcView.shot_body_hit
func shot_body_trace(eye: Vector3, dir: Vector3, reach: float) -> Dictionary[String, Variant]:
	return _view_native.call(&"shot_body_hit", self, eye, dir, reach)  # perf-lint: allow dynamic_call optional native class


static var _port_roof: Object = ClassDB.instantiate(&"GSSimFcLate") if ClassDB.class_exists(&"GSSimFcLate") else null

## The layout's masks, read once when the world's physics layout changes.
# hot-script: hook once a map
# native-twin: GSSimFcLate.take_roof_layout
func _take_roof_layout(layout: GSPhysicsLayout) -> void:
	_port_roof.take_roof_layout(self, layout)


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


# native-twin: GSSimFcClientLoop.frame
func _process(delta: float) -> void:
	_loop.frame(self, delta)


# native-twin: GSSimFcClientLoop.step
func _physics_process(delta: float) -> void:
	_loop.step(self, delta)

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
	var sights: bool = view_model.has_method(&"can_cycle_sight") and view_model.can_cycle_sight()  # perf-lint: allow dynamic_call an older fc_weapons has no canted sight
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
		if player != null and player.is_alive() and _fire_keys != null:
			_fire_keys.press(player.arsenal, _last_slot, AwWeaponIds.thrown_slot())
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

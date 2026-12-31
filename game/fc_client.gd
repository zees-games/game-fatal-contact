extends "fc_client_frame_presentation.gd"

const FcHeldRelease := preload("fc_held_release.gd")
const FcThermalHud := preload("fc_thermal_hud.gd")
const FcLockHud := preload("fc_lock_hud.gd")

const FcPlayerFigure := preload("fc_player_figure.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")

## The native node owns the frame and physics callbacks. Give it the game resources once.
func _init() -> void:
	configure_client({
		"attach": FcBindings.ATTACH, "slots": FcBindings.SLOTS,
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

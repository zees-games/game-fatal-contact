extends Node

## A hosted solo server (its own process) sends a shot along the command's reticle offset, not along the view: the
## client's measured offset is replaced with a fixed, clearly non-zero one, and the server's shot log says where it went.

const FcBindings := preload("../game/fc_bindings.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcSimHost := preload("../game/fc_sim_host.gd")
const FcWeaponCommand := preload("../game/fc_weapon_command.gd")
const FcPresentation := preload("../game/fc_presentation.gd")

## (pitch, yaw) degrees; unequal, so a swapped axis shows.
const OFFSET := Vector2(1.2, -1.8)
const NEAR_DEG := 0.1
const FAR_DEG := 0.5
const LOG := "user://logs/sim_server_headless_hosted_reticle.log"


## The game's `GSSimShotAim`, with the offset the client measures off its view model replaced by [member offset].
class Forced extends RefCounted:
	var real: Object
	var offset := Vector2.ZERO
	## (yaw, pitch) of the last command built, before any offset.
	var view := Vector2.ZERO

	func measure(fire: Object, player: Variant, mv: Object, aimed: bool) -> void:
		real.call(&"measure", fire, player, mv, aimed)
		view = Vector2(float(mv.get("yaw")), float(mv.get("pitch")))
		fire.set("reticle", offset)

	func aim(mv: Object, fire: Variant) -> Vector2:
		return real.call(&"aim", mv, fire)

	func sanitise(mv: Object, fire: Object) -> void:
		real.call(&"sanitise", mv, fire)

	func apply(player: Variant, mv: Object, fire: Variant) -> void:
		real.call(&"apply", player, mv, fire)

	func apply_net(player: Variant, identity: Variant, command: Object) -> void:
		real.call(&"apply_net", player, identity, command)


var _checks := 0
var _failed := 0
var _client: Node = null
var _shot: Dictionary = {}
var _forced := Forced.new()


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var _scratch := FcPresentation.use_scratch_settings("headless_hosted_reticle")
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())


static func _forward(yaw_pitch: Vector2) -> Vector3:
	var yaw := deg_to_rad(yaw_pitch.x)
	var pitch := deg_to_rad(yaw_pitch.y)
	return Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))


func _run() -> void:
	print("game-fatal-contact: a hosted server shoots along the command's reticle offset")
	_forced.real = FcWeaponCommand.shot
	FcWeaponCommand.shot = _forced
	FcSimHost.forced = 1
	FcSimHost.server_log = LOG
	FcSimHost.ask_map = "dm_box"
	FcSimHost.ask_cvars = PackedStringArray(["sv_shot_debug=1", "sv_ballistics_enabled=0", "mp_loadout_allow=primary=tag:scoped"])
	FcSimHost.hold_joined_sec = 1.0
	for act in [FcBindings.FIRE, FcBindings.AIM]:
		if not InputMap.has_action(act):
			InputMap.add_action(act)
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("offline_bots", 1)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	var limit := FcSimHost.BOOT_LIMIT_SEC + FcSimHost.JOIN_LIMIT_SEC + FcSimHost.hold_joined_sec + 60.0
	var built := await _until(func() -> bool: return _client.get("game") != null, limit)
	_check(built, "the hosted client builds")
	if not built:
		await _end()
		return
	# One tap that is not judged: the first one after joining runs while the client clock still settles.
	await _fire(Vector2.ZERO)
	var shots: Array[Dictionary] = []
	for offset: Vector2 in [Vector2.ZERO, OFFSET]:
		var shot := await _fire(offset)
		_check(not shot.is_empty(), "a shot left with offset %s" % offset)
		if shot.is_empty():
			await _end()
			return
		shots.append(shot)
	# The server buffers its log while it runs: stop it, then read.
	if FcSimHost.live != null:
		FcSimHost.live.call("stop")
	var text := FileAccess.get_file_as_string(ProjectSettings.globalize_path(LOG))
	for shot in shots:
		_judge(shot, text)
	await _end()


## Scopes in, taps once with [param offset] on the command and returns the shot the client predicted.
func _fire(offset: Vector2) -> Dictionary:
	_forced.offset = offset
	var alive := await _until(func() -> bool:
		var p: Object = _client.get("player")
		return p != null and bool(p.call("is_alive")), 60.0)
	if not alive:
		return {}
	var me: FcPlayer = _client.get("player")
	var used := func(outcome: GSWeaponOutcome) -> void:
		if _shot.is_empty() and not outcome.shots.is_empty():
			var s: GSShot = outcome.shots[0]
			_shot = {"tick": s.tick, "dir": s.direction.normalized(), "view": _forced.view, "offset": _forced.offset}
	me.used.connect(used)
	Input.action_press(FcBindings.AIM)
	# Past the draw, the scope-in and the last tap's bolt.
	await get_tree().create_timer(3.0).timeout
	_shot = {}
	Input.action_press(FcBindings.FIRE)
	await _until(func() -> bool: return not _shot.is_empty(), 1.0)
	# A charged rifle fires on release.
	await get_tree().create_timer(1.0).timeout
	Input.action_release(FcBindings.FIRE)
	await _until(func() -> bool: return not _shot.is_empty(), 5.0)
	await get_tree().create_timer(1.0).timeout
	Input.action_release(FcBindings.AIM)
	me.used.disconnect(used)
	return _shot.duplicate()


func _judge(shot: Dictionary, server_text: String) -> void:
	var tick := int(shot["tick"])
	var dir := Vector3.INF
	var pattern := RegEx.create_from_string("dir=\"?\\(([^,]+), ([^,]+), ([^)]+)\\)")
	for line in server_text.split("\n"):
		if not line.contains("shot debug") or not line.contains(" by=1 ") or line.contains("fire refused"):
			continue
		var at := line.find(" tick=")
		if at < 0 or absi(line.substr(at + 6).get_slice(" ", 0).to_int() - tick) > 1:
			continue
		var found := pattern.search(line)
		if found != null:
			dir = Vector3(found.get_string(1).to_float(), found.get_string(2).to_float(), found.get_string(3).to_float()).normalized()
	var offset: Vector2 = shot["offset"]
	var view: Vector2 = shot["view"]
	_check(dir != Vector3.INF, "the server resolved the shot of tick %d" % tick)
	if dir == Vector3.INF:
		return
	var aimed := rad_to_deg(dir.angle_to(_forward(view + Vector2(offset.y, offset.x))))
	var from_view := rad_to_deg(dir.angle_to(_forward(view)))
	_check(aimed < NEAR_DEG, "offset %s: the server's shot goes along view plus offset" % offset, "%.3f deg off, %.3f from the view" % [aimed, from_view])
	if offset != Vector2.ZERO:
		_check(from_view > FAR_DEG, "offset %s: the server's shot is clearly off the view" % offset, "%.3f deg" % from_view)
	var predicted: Vector3 = shot["dir"]
	var apart := rad_to_deg(dir.angle_to(predicted))
	_check(apart < NEAR_DEG, "offset %s: the client predicted the server's direction" % offset, "%.3f deg apart" % apart)


func _end() -> void:
	Input.action_release(FcBindings.AIM)
	Input.action_release(FcBindings.FIRE)
	FcWeaponCommand.shot = _forced.real
	FcSimHost.forced = -1
	FcSimHost.ask_map = ""
	FcSimHost.ask_cvars = PackedStringArray()
	if _client != null:
		_client.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
	print("headless_hosted_reticle: %d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)

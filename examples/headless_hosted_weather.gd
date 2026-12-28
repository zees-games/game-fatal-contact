extends Node

const FcPresentation := preload("../game/fc_presentation.gd")
const FcSimHost := preload("../game/fc_sim_host.gd")

## A solo game's server is a second process: the weather, the hour and the light level set there must be what the client draws, because the client only hears
## of them on the wire as it joins. The client's own cvars stay at their defaults, so a value read locally fails here.

const LOG := "user://logs/sim_server_hosted_weather.log"
const CHECKS := 6

var _checks := 0
var _failed := 0
var _client: Node = null


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var _scratch := FcPresentation.use_scratch_settings("headless_hosted_weather")
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
		print("  [FAIL] %s  (%s)" % [what, detail])


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())


func _air() -> Node:
	var game: Object = _client.get("game")
	return game.get("air") if game != null else null


func _run() -> void:
	print("game-fatal-contact: a solo client draws its server's weather, hour and light")
	FcSimHost.forced = 1
	FcSimHost.ask_map = "dm_box"
	FcSimHost.hold_joined_sec = 1.0
	FcSimHost.server_log = LOG
	FcSimHost.ask_cvars = PackedStringArray(["sv_weather=rain", "sv_time_of_day=night", "sv_light_level=0.5"])
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("offline_bots", 1)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	var limit := FcSimHost.BOOT_LIMIT_SEC + FcSimHost.JOIN_LIMIT_SEC + FcSimHost.hold_joined_sec + 30.0
	var told := await _until(func() -> bool: return _air() != null and _air().get("kind") == &"rain", limit)
	_check(told, "the joiner hears the server's rain", str(_air().get("kind")) if _air() != null else "no air")
	if _air() != null:
		_check(FcSimHost.live != null, "the match runs in the server process")
		_check(not bool(_air().get("authority")), "the client's weather is the server's, not its own")
		_check(int(_air().get("weather_seed")) != 0, "the joiner has the server's seed", str(_air().get("weather_seed")))
		_check(is_zero_approx(float(_air().call("hour_now"))), "the joiner has the server's hour", str(_air().call("hour_now")))
		_check(is_equal_approx(float(_air().get("light_level")), 0.5), "the joiner has the server's light level", str(_air().get("light_level")))
	_end()


func _end() -> void:
	FcSimHost.forced = -1
	FcSimHost.ask_map = ""
	FcSimHost.ask_cvars = PackedStringArray()
	_client.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	if _checks != CHECKS:
		_failed += 1
		print("  [FAIL] %d checks ran, %d expected" % [_checks, CHECKS])
	print("headless_hosted_weather: %d passed, %d failed" % [_checks - mini(_failed, _checks), _failed])
	get_tree().quit(1 if _failed > 0 else 0)

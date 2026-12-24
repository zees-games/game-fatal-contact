extends Node

const FcPresentation := preload("../game/fc_presentation.gd")
const FcSettledPass := preload("../game/fc_settled_pass.gd")
const FcSimHost := preload("../game/fc_sim_host.gd")

## A hosted solo match plays to its end and into the next round, and a server that dies afterwards is named in the log.
## The owner's match stopped for good at the end of round 1: the server had died without a word.
## `-- --map cp-orange-x3 --mode tdm --bots 31` plays that match.

const TIME_LIMIT_SEC := 20
## The end screen (15 s), the final killcam (8 s) and the next warmup, with room for a slow box.
const NEXT_ROUND_SEC := 90.0

var _checks := 0
var _failed := 0
var _client: Node = null


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var _scratch := FcPresentation.use_scratch_settings("headless_sim_match_end")
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	if not condition or OS.get_environment("VERBOSE") != "":
		print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(flag)
	return args[index + 1] if index >= 0 and index + 1 < args.size() else fallback


func _run() -> void:
	print("game-fatal-contact: a hosted match ends and the next round starts")
	_check(FcSettledPass.rows_of(null).is_empty(), "a native pass that answered null counts as no rows")
	_check(FcSettledPass.rows_of(PackedFloat64Array([1.0])).size() == 1, "a native pass's rows are kept")
	var bots := _arg("--bots", "7").to_int()
	FcSimHost.server_log = "user://logs/sim_server_match_end.log"
	FcSimHost.forced = 1
	FcSimHost.ask_quiet = "2"
	FcSimHost.ask_map = _arg("--map", "dm_box")
	FcSimHost.ask_mode = _arg("--mode", "tdm")
	FcSimHost.ask_cvars = PackedStringArray(["fc_timelimit=%d" % TIME_LIMIT_SEC])
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("offline_bots", bots)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	var built := await _until(func() -> bool: return _client.get("game") != null,
		FcSimHost.BOOT_LIMIT_SEC + FcSimHost.JOIN_LIMIT_SEC + 30.0)
	var host: FcSimHost = _client.get("_sim_host")
	_check(built and host != null and host.up, "the client joined its own server", _log_end())
	if not built or host == null:
		_end()
		return
	await _play_through(host)
	await _kill_checks(host)
	_end()


## The client follows the server's match: the first round, its end, the round after it.
func _play_through(host: FcSimHost) -> void:
	var pid: int = host.get("_pid")
	var match_node: Object = (_client.get("game") as Object).get("match_node")
	var state_is := func(wanted: int) -> bool: return int(match_node.get("state")) == wanted
	var live := await _until(state_is.bind(GSMatch.State.LIVE), 60.0)
	_check(live, "the first round is played", _log_end())
	var ended := await _until(state_is.bind(GSMatch.State.MATCH_END), TIME_LIMIT_SEC + 60.0)
	_check(ended, "the match ends at its time limit", _log_end())
	var again := await _until(state_is.bind(GSMatch.State.LIVE), NEXT_ROUND_SEC)
	_check(again, "the next round starts after the match end", _log_end())
	_check(OS.is_process_running(pid), "the server lived through the match end", _log_end())
	# A debug build outlives a null answer from a panicked native call with a script error; a release build dies of it.
	var text := FileAccess.get_file_as_string(FcSimHost.server_log)
	_check(text.contains("LIVE -> MATCH_END"), "the server's log has the match end")
	_check(not text.contains("SCRIPT ERROR"), "no script error in the server on the way", text.substr(maxi(text.find("SCRIPT ERROR"), 0), 400))


## A server that ends by itself leaves its exit code and its stderr with the client. Kills only the server this suite started.
func _kill_checks(host: FcSimHost) -> void:
	var pid: int = host.get("_pid")
	var watch: Object = host.get("_watch")
	_check(FileAccess.file_exists(str(watch.get("err_path"))), "the server's stderr has a file", str(watch.get("err_path")))
	# From outside, as a crash comes: OS.kill reaps the child itself, and the exit code then reads 0.
	var _sent := OS.execute("kill", ["-SEGV", str(pid)])
	var _told := await _until(func() -> bool: return str(watch.get("lost")) != "", 10.0)
	var why := str(watch.get("lost"))
	_check(why.begins_with("exit ") and why.contains("sim_server_match_end.log"), "a server that dies is logged with its exit code", why)
	_check(not why.begins_with("exit 0 "), "the exit code is the crash's own", why)
	_check(FileAccess.get_file_as_string(str(watch.get("err_path"))).contains("signal 11"), "the crash report is in the server's stderr file", why)


func _log_end() -> String:
	var lines := FileAccess.get_file_as_string(FcSimHost.server_log).strip_edges().split("\n", false)
	return " | ".join(lines.slice(maxi(lines.size() - 6, 0)))


func _end() -> void:
	FcSimHost.forced = -1
	FcSimHost.ask_map = ""
	FcSimHost.ask_mode = ""
	FcSimHost.ask_quiet = ""
	FcSimHost.ask_cvars = PackedStringArray()
	if _client != null:
		_client.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
	FcSimHost.server_log = FcSimHost.SERVER_LOG
	print("headless_sim_match_end: %d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)

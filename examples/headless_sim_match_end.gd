extends Node

const FcPresentation := preload("../game/fc_presentation.gd")
const FcQuietPeers := preload("../game/fc_quiet_peers.gd")
const FcSettledPass := preload("../game/fc_settled_pass.gd")
const FcSimHost := preload("../game/fc_sim_host.gd")

## A hosted solo match plays to its end and into the next round, and a server that dies afterwards is named in the log.
## The owner's match stopped for good at the end of round 1: the server had died without a word.
## `-- --map cp-orange-x3 --mode tdm --bots 31` plays that match.

const TIME_LIMIT_SEC := 20
## The end screen (15 s), the final killcam (8 s) and the next warmup, with room for a slow box.
const NEXT_ROUND_SEC := 90.0
## A client in a long frame reads nothing. At 66 snapshots a second its socket's buffer (about 112 packets) is full in under two seconds.
const FREEZE_MSEC := 5000
const RECEIVE_BUFFER_PACKETS := 112
## How long the kernel may take to write a crashed server's core.
const CORE_SEC := 120.0
## The first line of the engine's crash report.
const CRASH_LINE := "handle_crash:"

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
	_quiet_checks()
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
	_log_checks()
	_end()


## The client follows the server's match: the first round, its end, the round after it.
func _play_through(host: FcSimHost) -> void:
	var pid: int = host.get("_pid")
	var match_node: Object = (_client.get("game") as Object).get("match_node")
	var state_is := func(wanted: int) -> bool: return int(match_node.get("state")) == wanted
	var live := await _until(state_is.bind(GSMatch.State.LIVE), 60.0)
	_check(live, "the first round is played", _log_end())
	if live and OS.has_feature("linux"):
		await _freeze_check(host)
	var ended := await _until(state_is.bind(GSMatch.State.MATCH_END), TIME_LIMIT_SEC + 60.0)
	_check(ended, "the match ends at its time limit", _log_end())
	var again := await _until(state_is.bind(GSMatch.State.LIVE), NEXT_ROUND_SEC)
	_check(again, "the next round starts after the match end", _log_end())
	_check(OS.is_process_running(pid), "the server lived through the match end", _log_end())


## What the server wrote over the match. Read once it has ended: the engine keeps up to 4096 bytes of a running process's log
## to itself until an error line, and the crash report is one.
func _log_checks() -> void:
	# A debug build outlives a null answer from a panicked native call with a script error; a release build dies of it.
	var text := FileAccess.get_file_as_string(FcSimHost.server_log).get_slice(CRASH_LINE, 0)
	_check(text.contains("LIVE -> MATCH_END"), "the server's log has the match end")
	var held := text.get_slice("LIVE -> MATCH_END", 1).get_slice("COUNTDOWN -> LIVE", 0)
	_check(not held.contains("bot stranded"), "no bot held still at the match end reports itself stranded", "%d reports" % held.count("bot stranded"))
	_check(not text.contains("SCRIPT ERROR"), "no script error in the server on the way", text.substr(maxi(text.find("SCRIPT ERROR"), 0), 400))


## What the server sends a client it hears nothing from, on a clock of its own: 66 ticks a second, two packets a tick.
func _quiet_checks() -> void:
	var quiet := FcQuietPeers.new()
	_check(quiet.lets(7, 1, 90_000_000, 985), "a peer never heard of is not held")
	var _first := quiet.heard(7, 0)
	var sent := 0
	var split := 0
	for tick in range(1, 30 * 66 + 1):
		var now := tick * 1_000_000 / 66
		var first := quiet.lets(7, tick, now, 985)
		var second := quiet.lets(7, tick, now + 50, 985)
		sent += int(first) + int(second)
		split += int(first != second)
	_check(split == 0, "the parts of one snapshot go out together or not at all", str(split))
	_check(sent > 40 and sent < RECEIVE_BUFFER_PACKETS * 3 / 4, "30 s of silence do not fill a client's receive buffer", "%d datagrams" % sent)
	var _none := quiet.heard(7, 30_100_000)
	var full := true
	for tick in 12:
		full = full and quiet.lets(7, 3000 + tick, 30_100_000 + tick * 15_000, 985)
	_check(full, "the first packet heard brings the full rate back")
	quiet.forget(7)
	_check(quiet.lets(7, 9000, 90_000_000, 985), "a peer that left is forgotten")
	_event_checks()


## The events of a server full of shooting bots, two a tick, to a client that freezes.
func _event_checks() -> void:
	var quiet := FcQuietPeers.new()
	var _first := quiet.heard(7, 0)
	var got: Array[int] = []
	var early := 0
	var in_freeze := 0
	for tick in range(1, 20 * 66 + 1):
		var now := tick * 1_000_000 / 66
		if quiet.lets(7, tick, now, 985):
			for event in quiet.due(7, now):
				got.append(event.decode_u32(0))
		for n in 2:
			var event := PackedByteArray()
			var _size := event.resize(40)
			event.encode_u32(0, tick * 2 + n)
			if not quiet.keeps(7, event):
				got.append(tick * 2 + n)
				early += 1
		if tick == 9 * 66:
			in_freeze = got.size()
	_check(early > 0 and in_freeze == early and early <= FcQuietPeers.FREE_DATAGRAMS * 2, "a frozen client's events wait", "%d sent, %d by 9 s" % [early, in_freeze])
	_check(got.size() > in_freeze, "a client that stays silent still gets some", str(got.size() - in_freeze))
	for event in quiet.heard(7, 20_100_000):
		got.append(event.decode_u32(0))
	var in_order := got.size() == 20 * 66 * 2
	for i in got.size():
		in_order = in_order and got[i] == i + 2
	_check(in_order, "once heard it has every event, once and in order", str(got.size()))
	_check(not quiet.keeps(7, PackedByteArray([1])), "and the next one goes at once")


## A frozen client's socket loses nothing: a lost match event is sent again only after seconds, and the match stands still on the client until then.
func _freeze_check(host: FcSimHost) -> void:
	var enet: Object = host.link.multiplayer.multiplayer_peer.get("inner")
	var port := (enet as ENetMultiplayerPeer).host.get_local_port() if enet is ENetMultiplayerPeer else 0
	_check(port > 0, "the client is on UDP")
	var before := _socket_drops(port)
	_check(before == 0, "the join loses no packet", "dropped %d" % before)
	OS.delay_msec(FREEZE_MSEC)
	var after := _socket_drops(port)
	_check(before >= 0 and after == before, "a client frozen for %d s loses no packet" % (FREEZE_MSEC / 1000), "dropped %d -> %d" % [before, after])


## The packets the kernel has dropped at this process's UDP socket on [param port]; -1 when there is no such socket.
func _socket_drops(port: int) -> int:
	var out := []
	var _code := OS.execute("cat", ["/proc/net/udp", "/proc/net/udp6"], out)
	for line in str(out[0]).split("\n"):
		var fields := line.split(" ", false)
		if fields.size() >= 13 and fields[0] != "sl" and fields[1].get_slice(":", 1).hex_to_int() == port:
			return fields[12].to_int()
	return -1


## Crashes the server from outside, as a crash comes: OS.kill reaps the child itself, and the exit code then reads 0.
## Only while its main thread is stopped in the engine's own code: a signal that lands inside libc's malloc leaves the engine's
## crash handler waiting in realloc for a lock its own thread holds, with no report and no end.
func _crash(pid: int) -> void:
	var maps: Array = []
	var _found := OS.execute("grep", ["r-xp.* %s$" % OS.get_executable_path(), "/proc/%d/maps" % pid], maps)
	var code := str(maps[0]).get_slice(" ", 0).split("-")
	for tries in 500:
		var at: Array = []
		var _read := OS.execute("sh", ["-c", "kill -STOP %d; cat /proc/%d/syscall" % [pid, pid]], at)
		# "-1 <stack pointer> <program counter>" when stopped outside a system call.
		var words := str(at[0]).strip_edges().split(" ")
		var pc := words[2].hex_to_int() if words.size() == 3 else 0
		var safe := code.size() == 2 and pc >= code[0].hex_to_int() and pc < code[1].hex_to_int()
		var _sent := OS.execute("sh", ["-c", ("kill -SEGV %d; " % pid if safe else "") + "kill -CONT %d" % pid])
		if safe:
			print("  crashed in the engine's own code, try %d" % (tries + 1))
			return
	print("  never caught in the engine's own code: crashed at a random point")
	var _killed := OS.execute("kill", ["-SEGV", str(pid)])


## A server that ends by itself leaves its exit code and its stderr with the client. Kills only the server this suite started.
func _kill_checks(host: FcSimHost) -> void:
	var pid: int = host.get("_pid")
	var watch: Object = host.get("_watch")
	_check(FileAccess.file_exists(str(watch.get("err_path"))), "the server's stderr has a file", str(watch.get("err_path")))
	var said := FileAccess.get_file_as_string(str(watch.get("err_path")))
	_check(OS.is_process_running(pid) and not said.contains(CRASH_LINE), "the server has not crashed by itself", said.substr(maxi(said.find(CRASH_LINE), 0), 400))
	print("  the suite now crashes the server itself: the signal 11 report below is expected")
	_crash(pid)
	# A crashed process still runs while the kernel writes its core, which takes longer than any fixed wait on some boxes.
	var gone := await _until(func() -> bool: return not OS.is_process_running(pid), CORE_SEC)
	_check(gone, "the crashed server has ended")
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

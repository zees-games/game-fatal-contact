extends Node

const FcPresentation := preload("../game/fc_presentation.gd")
const FcSimHost := preload("../game/fc_sim_host.gd")
const FcMaps := preload("../game/fc_maps.gd")
const FcSimServer := preload("../game/fc_sim_server.gd")
const FcSimPacer := preload("../game/fc_sim_pacer.gd")
const FcSimBootDiag := preload("../game/fc_sim_boot_diag.gd")
const FcHostConsole := preload("../game/fc_host_console.gd")
const FcHostWire := preload("../game/fc_host_wire.gd")

## `--sim_host 1`: the solo game runs as a loopback server process and this client joins it, so
## the simulation is off the render thread. Off unless asked for; the client sees the bots, lives,
## and the server process ends with the client.

const BOTS := 4
## Seconds the client may take to build once its host answered (or failed, and it plays in-process).
const BUILD_SEC := 30.0

var _checks := 0
var _failed := 0
var _client: Node = null
var _errors: RouteErrors = null


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var _scratch := FcPresentation.use_scratch_settings("headless_sim_host")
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


func _players() -> int:
	var game: Object = _client.get("game")
	return (game.call("players") as Array).size() if game != null else 0


## What a tool asks of the host. quiet "2" is a player's level: the log keeps the NATIVE, TICK and PACE windows (checked after the stop).
func _set_asks() -> void:
	FcSimHost.forced = 1
	FcSimHost.ask_quiet = "2"
	FcSimHost.ask_map = "dm_box"
	FcSimHost.ask_mode = "ctf"


func _run() -> void:
	print("game-fatal-contact: the solo game hosted beside the client")
	_errors = RouteErrors.new()
	OS.add_logger(_errors)
	_check_offline()
	await _check_silence()

	_check_boot_diag()
	_set_asks()
	# As long as a slow machine builds after joining; headless builds in the same frame and hid the spam.
	FcSimHost.hold_joined_sec = 3.0
	_check(FcSimHost.wanted(), "a tool can ask for it")
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	# What a bench sets: the host is joined all the same.
	_client.set("force_offline", true)
	_client.set("offline_bots", BOTS)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	# As long as the host itself may take (boot, join, the hold) and a build after it: a flat 90 s was shorter than
	# the host's own 60 + 30 + 3, so a loaded laptop failed here while the host was still within its limits.
	var limit := FcSimHost.BOOT_LIMIT_SEC + FcSimHost.JOIN_LIMIT_SEC + FcSimHost.hold_joined_sec + BUILD_SEC
	var added_msec := Time.get_ticks_msec()
	var built := await _until(func() -> bool: return _client.get("game") != null, limit)
	print("  the client built %.1f s after it was added (limit %.0f s)" % [(Time.get_ticks_msec() - added_msec) / 1000.0, limit])
	_check(built, "the client builds once the server answered", "" if built else _host_state())
	if not built:
		_end()
		return
	var host: FcSimHost = _client.get("_sim_host")
	_check(host != null and host.up, "the client joined its own server")
	if host == null:
		_end()
		return
	var pid: int = host.get("_pid")
	var game: Object = _client.get("game")
	_check(not bool(game.get("is_authority")), "this process is not the authority")
	_check(not bool(_client.get("_offline")), "the client runs the connected path")
	var platform: Object = _client.get("platform")
	_check(platform != null and bool(platform.get("local_link")) and platform.get("link") == host.link,
		"the platform holds the host's link as local, so --offline keeps it")
	var seen := await _until(func() -> bool: return _players() >= BOTS + 1, 40.0)
	# On a swapping laptop (server boot ~110 s) the client joined, built, then saw nobody: where the host and its server were then.
	_check(seen, "the client sees itself and the bots", "%d of %d" % [_players(), BOTS + 1] + ("" if seen else "; " + _host_state()))
	# The server sent snapshots from the join, while the client still built the scene its `Server/Arena` sits in:
	# the owner's console had a screenful of these for the first 30 s of every solo start.
	var lost := _errors.seen()
	_check(lost.is_empty(), "no call from the server arrives before the client's node it is addressed to",
		"%d, first: %s" % [lost.size(), lost[0] if not lost.is_empty() else ""])
	# A client's own `mode` stays the default; what the server plays arrives as `shown_mode`.
	var served := await _until(func() -> bool:
		var shown: Object = game.get("shown_mode")
		return shown != null and String(shown.get("id")) == "ctf", 20.0)
	var shown_now: Object = game.get("shown_mode")
	_check(served, "the server plays the mode that was asked for", "none" if shown_now == null else String(shown_now.get("id")))
	var alive := await _until(func() -> bool:
		var p: Object = _client.get("player")
		return p != null and bool(p.call("is_alive")), 40.0)
	_check(alive, "the local player is alive on the server")
	# The boot map's match must start running without waiting for a map change.
	var running := await _until(func() -> bool:
		var match_node: Object = game.get("match_node")
		return match_node != null and int(match_node.get("state")) != GSMatch.State.IDLE, 15.0)
	_check(running, "the boot map's match runs before any map change")
	await _synced_checks()
	await _first_map_checks(game)
	_check(OS.is_process_running(pid), "the server process is running")
	await _menu_checks(host)
	_board_checks()
	await _kill_feed_checks(host, game)
	await _drop_checks()
	await _owner_checks(game)
	_check(OS.is_process_running(pid), "the server process outlived all of that")
	_check_graceful_stop(host, pid)

	_client.queue_free()
	_client = null
	var gone := await _until(func() -> bool: return not OS.is_process_running(pid), 20.0)
	_check(gone, "the server process ends with the client")
	_end()


## The host asks its server to quit before killing it: a killed child loses the log it still buffers (the owner's
## sim_server.log stopped at exactly 4096 bytes), so the line the server prints on the way out must be in the log.
func _check_graceful_stop(host: Node, pid: int) -> void:
	var log_path := ProjectSettings.globalize_path(FcSimHost.server_log)
	var t0 := Time.get_ticks_msec()
	host.call(&"stop")
	var took := Time.get_ticks_msec() - t0
	_check(not OS.is_process_running(pid), "the host's stop ends the server process")
	var text := FileAccess.get_file_as_string(log_path)
	_check(text.contains("SIM_HOST_STOPPED"), "the server quits when asked, so its log is complete",
		"%d bytes, %d ms" % [text.length(), took])
	_check_kept_windows(text)
	_check(took < int(FcSimHost.STOP_WAIT_SEC * 1000.0), "it quit before the host would have killed it", "%d ms" % took)


## The child's own log must carry what an owner's Windows run is analysed from: the boot lines (library, process QoS, priority)
## and, at the player's quiet level, each window's NATIVE, TICK and PACE lines, but not the bench-only ones.
func _check_kept_windows(text: String) -> void:
	_check(text.contains("SIM_HOST_BOOT gs-sim tag="), "the child's log says which gs-sim library it runs")
	_check(text.contains("SIM_HOST_BOOT process qos:"), "the child's log says what the process QoS call did")
	_check(text.contains("SIM_HOST_BOOT priority"), "the child's log says its priority class (or why not)")
	_check(text.contains("SIM_HOST_TICK ms |"), "the child's log keeps the SIM_HOST_TICK windows at quiet 2")
	_check(text.contains("SIM_HOST_PACE ms |"), "the child's log keeps the SIM_HOST_PACE windows at quiet 2")
	_check(text.contains("SIM_HOST_NATIVE "), "the child's log keeps the SIM_HOST_NATIVE windows at quiet 2")
	_check(not text.contains("SIM_HOST_NET ms/tick"), "quiet 2 leaves the bench-only lines out of the log")


func _check_boot_diag() -> void:
	_check(FcSimHost.quiet_level(-1, false) == "2" and FcSimHost.quiet_level(1, false) == "" and FcSimHost.quiet_level(-1, true) == ""
		and FcSimHost.quiet_level(1, false, "1") == "1", "a player's game runs the child at quiet 2; a tool or a bench reads every line")
	var old := FcSimBootDiag.library_line("unknown", true, false, 1, PackedStringArray())
	_check(old.contains("tag=unknown") and old.contains("apply_process_qos=NO") and old.contains("no gs_sim library file found"),
		"a library without apply_process_qos is named as such", old)
	var fresh := FcSimBootDiag.library_line("v0.2.53", true, true, 1, PackedStringArray(["gs_sim.dll 100 bytes t"]))
	_check(fresh.contains("tag=v0.2.53") and fresh.contains("apply_process_qos=yes") and fresh.contains("gs_sim.dll 100 bytes"), "a current library line", fresh)
	_check(FcSimBootDiag.qos_line("process qos 1: ok", true, 1) == "SIM_HOST_BOOT process qos: process qos 1: ok", "the QoS line quotes gs-sim's own")
	_check(FcSimBootDiag.qos_line("", false, 1).contains("no GSSimTimer.apply_process_qos") and FcSimBootDiag.qos_line("", true, 0).contains("off"),
		"a missing QoS call and a flagged-off one are told apart")
	_check(FcSimBootDiag.priority_probe_command(42, "x.txt", "Windows").contains("-Id 42") and FcSimBootDiag.priority_probe_command(42, "x.txt", "Linux") == "",
		"the priority probe is a Windows command")
	_check(FcSimBootDiag.priority_line("class=AboveNormal cpu_sec=1.0 threads=9\n", "Windows") == "SIM_HOST_BOOT priority class=AboveNormal cpu_sec=1.0 threads=9"
		and FcSimBootDiag.priority_line("", "Windows").contains("wrote nothing"), "the priority line carries the class or says why not")


func _synced_checks() -> void:
	var net: Object = _client.get("net")
	var synced := await _until(func() -> bool: return net != null and net.get("clock") != null and bool(net.get("clock").call("is_synced")), 20.0)
	_check(synced, "the clock is synced to the server")


func _check_priority() -> void:
	_check(FcSimHost.priority_command(42, "Windows").contains("-Id 42") and FcSimHost.priority_command(42, "Windows").contains("AboveNormal"), "Windows raises the sim host's priority")
	_check(FcSimHost.priority_command(42, "Linux") == "" and FcSimHost.priority_command(0, "Windows") == "", "other systems and a failed start leave it")


func _check_wanted_rules() -> void:
	_check(not FcSimHost.wanted(), "a suite's or a tool's client stays in this process")
	_check(FcSimHost.wanted(true), "the launched game is hosted")
	_check(FcSimHost.wanted_for(PackedStringArray(["--offline", "+bot_quota", "8"]), true), "a launcher's --offline is still hosted")
	_check(not FcSimHost.wanted_for(PackedStringArray(["--offline", "--sim_host", "0"]), true), "--sim_host 0 opts out under --offline")
	FcSimHost.forced = 0
	_check(not FcSimHost.wanted(true), "and can be told not to be")


## The pacer's cause for a window that fell behind (tick cost, starvation, coarse timer), and that it holds the deadline.
func _check_offline() -> void:
	_check_wanted_rules()
	_check_tick_tiers()
	_check_priority()
	_check_pacer()


func _check_pacer() -> void:
	var period := 15151
	_check(FcSimPacer.cause(40, 330, 0, 0, 0, 0, period).contains("ticks too dear"), "a tick dearer than the budget is named first")
	_check(FcSimPacer.cause(0, 330, 20, 20, 0, 0, period).contains("frames too dear"), "frames over a period with cheap ticks say the rest of the process is dear")
	_check(FcSimPacer.cause(0, 330, 0, 300, 9000, 0, period).contains("starved"), "a spin loop descheduled for 9 ms is starvation")
	_check(FcSimPacer.cause(0, 330, 0, 300, 0, 14500, period).contains("timer"), "sleeps overshooting by 14.5 ms are a coarse timer")
	_check(FcSimPacer.cause(0, 330, 0, 300, 500, 400, period).contains("no stall seen"), "nothing measured says so instead of guessing")
	# The owner's dm_box windows (fc-owner-lag-1): one 1.15 s gap at the step cap, cheap ticks, read "no stall seen".
	_check(FcSimPacer.cause(0, 330, 0, 250, 500, 400, period, 1150000, 2500).contains("one frame gap of 1150.0 ms"), "one frame gap past the step cap is named, not 'no stall seen'")
	_check(FcSimPacer.cause(1, 330, 0, 250, 500, 400, period, 1150000, 1100000).contains("one tick of 1100.0 ms"), "one huge tick behind the gap is named as a tick")
	_check(FcSimPacer.cause(0, 330, 0, 300, 500, 400, period, period * 4, 2500).contains("no stall seen"), "a gap the step cap catches up is not a lost-tick stall")
	var line := FcSimServer.behind_line(40.0, 66, 3.0, "timer: x")
	_check(line.contains("BEHIND") and line.contains("likely cause: timer: x"), "the behind line carries the cause", line)
	var frames := FcSimServer.frame_line(280, 5.0, 61000, 3, 16, 66, 1.0, 47, "paced by the engine")
	_check(frames.contains("frames 56.0/s") and frames.contains("gap max 61.0 ms") and frames.contains("at the step cap 3 (cap 16)")
		and frames.contains("time_scale 1.000") and frames.contains("ticks short 47") and frames.ends_with("paced by the engine"),
		"the frame line says frames a second, the longest gap, capped frames, time scale, the ticks short and who paces", frames)
	line = FcSimServer.behind_line(56.5, 66, 3.0, "", frames)
	_check(line.ends_with(" | " + frames), "a quiet game's behind line carries the frame evidence, no pacer needed", line)
	_check(FcSimServer.behind_line(65.0, 66, 3.0, "", frames) == "", "a window that held its rate stays quiet with frame evidence too")
	_check(FcSimServer.paces_here("auto", "Windows", false), "auto paces on Windows even when the boot probe found a fine timer")
	_check(not FcSimServer.paces_here("auto", "Linux", false) and FcSimServer.paces_here("auto", "Linux", true),
		"auto on Linux paces only on a coarse timer")
	_check(not FcSimServer.paces_here("0", "Windows", true) and FcSimServer.paces_here("1", "Linux", false), "0 never paces, 1 always")
	var pacer := FcSimPacer.new()
	var t0 := Time.get_ticks_usec()
	for i in 20:
		pacer.pace(200)
	var took := Time.get_ticks_usec() - t0
	_check(took >= 19 * 5000 and took < 20 * 5000 + 40000, "20 frames at 200 Hz take 100 ms, not more or less", "%d usec" % took)
	_check(pacer.window_line(200).begins_with("SIM_HOST_PACE ms | tick gap"), "the window line says its name")
	_check(pacer.window_line(200).ends_with("OS.delay_usec 1 ms steps + spin (no native timer)"), "the window line says the wait steps with OS.delay_usec")
	# gs-sim's precise timer when the library is linked: one sleep for the stretch, the same 100 ms, and the line names it.
	var native := FcSimPacer.new()
	var has_native := native.use_native_timer()
	t0 = Time.get_ticks_usec()
	for i in 20:
		native.pace(200)
	took = Time.get_ticks_usec() - t0
	_check(took >= 19 * 5000 and took < 20 * 5000 + 40000, "20 frames at 200 Hz on %s take 100 ms" % ("GSSimTimer" if has_native else "the fallback"), "%d usec" % took)
	var path := native.window_line(200)
	_check(path.contains("paced here: GSSimTimer") == has_native, "the window line names the native timer exactly when it is used", path)
	_check_pacer_catches_up(period)
	native.enabled = false
	_check(native.path() == "paced by the engine", "a pacer left off says the engine paces")


## One 60 ms spike with 9.5 ms ticks (the owner's Windows run): the pacer must be back at one tick a frame; the wait before it stayed at three.
func _check_pacer_catches_up(period: int) -> void:
	var caught := _paced_frames(period, 9500, true)
	_check(caught.x >= 65 and caught.y == 1, "after a spike the pacer is back at one tick a frame", str(caught))
	var waited := _paced_frames(period, 9500, false)
	_check(waited.x < 30 and waited.y >= 3, "--sim_pace_catchup 0 keeps the wait that bunched ticks", str(waited))
	_check(FcSimPacer.next_deadline(0, 500, period, true) == 500 + period, "the first frame waits one period")
	_check(FcSimPacer.next_deadline(1000, 1000 + period / 2, period, true) == 1000 + period, "a frame on time keeps the schedule")


## The engine's accumulator and the pacer on a made-up clock: (frames a second, most ticks in one frame) well after a 60 ms spike.
func _paced_frames(period: int, tick_usec: int, catching_up: bool) -> Vector2i:
	var now := 0
	var last := 0
	var owed := 0
	var deadline := 0
	var frames := 0
	var most := 0
	var spiked := false
	while now < 12000000:
		owed += now - last
		last = now
		var ticks := mini(owed / period, 8)
		owed -= ticks * period
		now += ticks * tick_usec + 1500
		if not spiked and now > 1000000:
			spiked = true
			now += 60000
		deadline = FcSimPacer.next_deadline(deadline, now, period, catching_up)
		now = maxi(now, deadline + FcSimPacer.WAKE_LATE_USEC)
		if now > 2000000:
			frames += 1
			most = maxi(most, ticks)
	return Vector2i(frames / 10, most)


## The solo server's rate by player count (FcConfig.solo_tick_tiers), and its loud line when it falls behind the clock.
func _check_tick_tiers() -> void:
	var spec := "players<=32:66,<=64:33,else:22"
	_check(FcSimServer.solo_tick_rate(spec, 32, 66) == 66, "16v16 solo keeps 66 Hz")
	_check(FcSimServer.solo_tick_rate(spec, 64, 66) == 33, "33-64 players tick at 33 Hz")
	_check(FcSimServer.solo_tick_rate(spec, 65, 66) == 22, "64 bots and you tick at 22 Hz")
	_check(FcSimServer.solo_tick_rate("", 65, 66) == 66, "an empty table keeps the configured rate")
	_check(FcSimServer.behind_line(65.0, 66, 12.0) == "", "a window that held its rate is quiet")
	var line := FcSimServer.behind_line(25.5, 66, 32.3)
	_check(line.contains("BEHIND") and line.contains("39%"), "a window at 25.5 of 66 says the game runs at 39% speed", line)
	var told := FcSimServer.behind_notice(25.5, 66)
	_check(told.contains("39%") and FcSimServer.behind_notice(65.0, 66) == "", "the player is told the same share, and nothing while it keeps up", told)
	_check(FcSimServer.notice_due(1000, -1, 60.0) and not FcSimServer.notice_due(30000, 1000, 60.0)
		and FcSimServer.notice_due(61000, 1000, 60.0), "the player's line is said as it falls behind, then once a minute")
	_check(FcSimServer.notice_due(6000, 1000, 0.0), "behind_notice_sec 0 says it on every behind report")
	var host := FcSimServer.new()
	host._tell_player(50.0, 66)
	_check(host._behind_said_ms < 0, "one slow window is not told to the player")
	host._tell_player(66.0, 66)
	host._tell_player(50.0, 66)
	_check(host._behind_said_ms < 0, "a slow window after a good one starts the count again")
	host._tell_player(50.0, 66)
	_check(host._behind_said_ms >= 0, "%d slow windows in a row are told" % FcSimServer.BEHIND_WINDOWS)
	host.free()
	var costs := PackedInt32Array()
	for i in 100:
		var _n := costs.push_back(1000 + i * 10)
	costs[99] = 40000
	var tick := FcSimServer.tick_line(costs, 66)
	_check(tick.contains("p50 1.50") and tick.contains("max 40.00") and tick.contains("over 1/100"),
		"the tick line has the median, the worst tick and the ticks over the 15 ms budget", tick)
	_check(FcSimServer.tick_line(PackedInt32Array(), 66).contains("no ticks"), "an empty window says so")
	# Two ticks: srv_net 20 ms = game 12 + bots 5 + netpull 1 + killview 0.4, and gs-net's own 0.7, leaving 0.9.
	var spans := {&"srv_net": PackedInt64Array([40000, 2, 0]), &"srv_game": PackedInt64Array([24000, 2, 0]),
		&"srv_bots": PackedInt64Array([10000, 2, 0]), &"srv_netpull": PackedInt64Array([2000, 33, 0]),
		&"srv_killview": PackedInt64Array([800, 2, 0]), &"tick_players": PackedInt64Array([20000, 2, 0])}
	var split := FcSimServer.net_split_line(spans, 2, 0.05, 0.05, 0.6)
	_check(split.contains("srv_net 20.000 = srv_game 12.000 + srv_bots 5.000") and split.contains("srv_pulls 0.000")
		and split.contains("send 0.600") and split.ends_with("rest 0.900") and not split.contains("tick_players"),
		"the net split names srv_net's direct parts, not their children, and what none of them owns", split)
	_check(FcSimServer.booting(true, false) and FcSimServer.booting(false, true) and not FcSimServer.booting(false, false),
		"a window that overlapped the boot warm is not counted behind; every later one is, so a slow sim in play is told")


## The footage's "The solo server did not answer 'host_change …'" on a 30 s map load: the deadline is
## silence, so the server's keep-alive lines hold an ask open for as long as it keeps saying them.
func _check_silence() -> void:
	var bridge := QuietBridge.new()
	var asker := FcHostConsole.new()
	asker.bridge = bridge
	asker.answer_sec = 0.6
	add_child(bridge)
	add_child(asker)
	var _bound := bridge.host_replied.connect(asker._on_replied)
	var got: Array = [null]
	var long_ask := func() -> void: got[0] = await asker.ask("host_change long -")
	long_ask.call()
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < 2000:
		bridge.host_replied.emit(bridge.last_seq, false, true, "")
		await get_tree().create_timer(0.2).timeout
	var held := got[0] == null
	bridge.host_replied.emit(bridge.last_seq, true, true, "")
	await get_tree().process_frame
	_check(held and got[0] != null and (got[0] as GSResult).ok, "keep-alive lines hold a slow host_change open past the answer time",
		"held %s, %s" % [held, "none" if got[0] == null else (got[0] as GSResult).ok])
	got[0] = null
	long_ask.call()
	var _gave_up := await _until(func() -> bool: return got[0] != null, 3.0)
	var said := "" if got[0] == null else ((got[0] as GSResult).error.message if not (got[0] as GSResult).ok else "ok")
	_check(said.contains("did not answer"), "a silent server is still answered for", said)
	asker.queue_free()
	bridge.queue_free()


class QuietBridge extends Node:
	signal host_replied(seq: int, done: bool, good: bool, text: String)
	var last_seq := 0

	func send_request(_kind: int, body: PackedByteArray = PackedByteArray()) -> void:
		last_seq = int(FcHostWire.read_line(GSNetReader.new(body))["seq"])


## The client is built on the server's map, so its announcement keeps that world instead of rebuilding it.
func _first_map_checks(game: Object) -> void:
	var session: Object = (_client.get("extras") as Object).get("maps").get("session")
	var announced := await _until(func() -> bool: return session.get("current") != null and not bool(_client.get("_level_busy")), 30.0)
	var builds := 0
	for m: Array in (load("res://game/fc_load_timeline.gd") as Script).get("_marks"):
		builds += 1 if str(m[2]) == "map_scene_built" else 0
	var drawn: Object = _client.get("_level_map")
	_check(announced and builds == 1, "the announced boot map keeps the level the client was set up on",
		"%d builds; drawn %s, game %s, movers %s" % [builds, drawn.get("id") if drawn != null else "none", game.get("map").get("id"), game.get("map_io") != null])


func _ask(line: String) -> GSResult:
	return await (_client.get("host_console") as Node).call("ask", line)


func _tick_of(answer: GSResult) -> int:
	return str(answer.value).get_slice("tick ", 1).to_int() if answer.ok else -1


func _row(prefix: String) -> String:
	for row: Dictionary in _client.call("map_menu_rows"):
		if str(row["id"]).begins_with(prefix) and not bool(row["current"]) and (prefix == "mode:" or str(row.get("detail", "")) == ""):
			return str(row["id"])
	return ""


## B and the team screen ask the server process over its link, as a connected client's do; the
## server must answer and not refuse them as "sending messages too quickly".
func _menu_checks(host: FcSimHost) -> void:
	var refused := [0]
	host.link.chat_received.connect(func(payload: Dictionary) -> void:
		if str(payload).contains("too quickly"):
			refused[0] += 1)
	var loadout: Object = _client.get("loadout_menu")
	_check(loadout != null and bool(loadout.call(&"is_online")), "the loadout menu asks the server process")
	if loadout == null:
		return
	var menu: Object = _client.get("game_menu")
	var opened := false
	for _press in range(8):
		loadout.call(&"open")
		var _answered := await _until(func() -> bool: return int(loadout.get(&"_waiting_since_msec")) < 0, 5.0)
		var screen: Object = menu.get(&"loadout_screen")
		if screen != null and bool(screen.call(&"is_open")):
			opened = true
			screen.call(&"close")
	var said := str(loadout.get(&"last_said"))
	_check(int(loadout.get(&"_waiting_since_msec")) < 0 and (opened or (said != "" and not said.contains("did not answer"))),
		"the server answers B", str(loadout.call(&"describe")))
	var teams: Object = menu.get(&"teams")
	_check(teams != null and teams.get(&"link") == host.link, "the team screen asks the server process too")
	await get_tree().create_timer(0.5).timeout
	_check(refused[0] == 0, "eight presses of B are not refused as too quick", "%d refusals" % refused[0])


## Solo CTF drew one column on Tab; a team mode gets the team board in solo too.
func _board_checks() -> void:
	var board: Object = _client.get("board")
	_check(board != null, "the client has a Tab board")
	if board == null:
		return
	var snap := {}
	board.call(&"_rows_from_match", snap)
	var sides: Array = snap.get("teams", [])
	var rows: Array = snap.get("players", [])
	var teamed := 0
	for row: Dictionary in rows:
		if int(row.get("team", 0)) > 0:
			teamed += 1
	_check(sides.size() == 2, "solo CTF's Tab board has both teams", str(sides))
	_check(teamed > 0, "and its rows carry their team", "%d of %d" % [teamed, rows.size()])


## Every kill was said again in chat; the feed top-right is the only place for it.
func _kill_feed_checks(host: FcSimHost, game: Object) -> void:
	var chat: Array[String] = []
	var kills: Array[String] = []
	var heard := func(payload: Dictionary) -> void: chat.append(str(payload))
	# A connected client hears a kill as the bridge's KILL, and its feed is built from that;
	# the server said it again in chat as `GSKillFeed.Entry`'s line, "<killer> [<cause>] <victim>".
	var killed := func(info: Dictionary) -> void:
		var victim: Object = game.call(&"player_for", int(info["victim_id"]))
		kills.append("[%s" % info["weapon"] if int(info["killer_id"]) != 0 else "died (%s)" % info["weapon"])
		if victim != null:
			kills.append("] %s" % victim.get(&"display_name"))
	var bridge: Object = _client.get("bridge")
	host.link.chat_received.connect(heard)
	bridge.connect(&"kill_received", killed)
	var bound := await _until(func() -> bool:
		var console: Node = _client.get("host_console")
		return console != null and (console.get("source") as GSConsoleRemote).names().has("bot_quota"), 20.0)
	var slay := ""
	if bound:
		for name: String in (_client.get("host_console").get("source") as GSConsoleRemote).names():
			if name.ends_with("slay"):
				slay = name
	var said := "no slay command"
	if slay != "":
		var slain: GSResult = await _ask("%s @alive" % slay)
		said = "ok" if slain.ok else slain.error.message
	var seen := await _until(func() -> bool: return kills.size() > 0, 10.0)
	await get_tree().create_timer(1.0).timeout
	_check(seen, "a slay reaches the client's kill feed", "%s: %s, %d kills" % [slay, said, kills.size()])
	var repeated: Array[String] = []
	for line in chat:
		for kill in kills:
			if line.contains(kill):
				repeated.append(line)
	_check(repeated.is_empty(), "no kill is said again in chat", str(repeated))
	host.link.chat_received.disconnect(heard)
	bridge.disconnect(&"kill_received", killed)


## A map folder dropped onto the window is copied, then the server process is told: M asks that process, so it is
## listed there at once, during CTF too (it plays free-for-all when picked).
func _drop_checks() -> void:
	if GSAddonApi.build_level("gs_map") < 24 or _client.get("host_console") == null:
		print("-- drop checks skipped: gs-map API %d" % GSAddonApi.build_level("gs_map"))
		return
	var source := "user://zz_sim_host_drop_src/convert"
	DirAccess.make_dir_recursive_absolute(source)
	for n in ["fixture.json", "fixture.bin"]:
		var _copied := DirAccess.copy_absolute("res://examples/local_maps".path_join(n), source.path_join(n))
	var was_listing := FcMaps.list_local
	FcMaps.list_local = true
	var refused: GSResult = await _ask("host_local no_such_map_local")
	_check(not refused.ok, "host_local refuses a map that is not there", "" if refused.ok else refused.error.message)
	var said: String = await _client.call("import_dropped", PackedStringArray([ProjectSettings.globalize_path(source)]))
	_check(said.begins_with("Added fixture (local).") and not said.contains("could not list"), "a dropped map is added and the server lists it", said)
	var maps: Object = (_client.get("game_menu") as Object).get("maps")
	maps.call("open")
	var offered := await _until(func() -> bool:
		for row: Dictionary in (maps.get("last_offer") as Dictionary).get("maps", []):
			if str(row.get("id", "")) == "map:fixture_local":
				return true
		return false, 10.0)
	_check(offered, "M, asked of the server process, offers it during CTF", str((maps.get("last_offer") as Dictionary).get("maps", []).size()))
	(_client.get("game_menu") as Object).call("close_all")
	FcMaps.list_local = was_listing
	for dir in ["user://zz_sim_host_drop_src/convert", "user://zz_sim_host_drop_src", "user://maps/fixture/convert", "user://maps/fixture"]:
		for n in DirAccess.get_files_at(dir):
			var _gone := DirAccess.remove_absolute(dir.path_join(n))
		var _removed := DirAccess.remove_absolute(dir)


## What solo does in its own process, asked of the server process: bots, difficulty, cheats, pause, map and mode.
## `give` is the owner's own, `@me` is the owner, and Tab offers weapons.
func _weapon_command_checks() -> void:
	var source := _client.get("host_console").get("source") as GSConsoleRemote
	var weapons := source.complete("give ", 256)
	_check(weapons.size() > 0, "Tab after give offers weapons", str(weapons.size()))
	_check(source.complete("give_to @me ", 256).size() == weapons.size(), "and after give_to and a name")
	_check(source.complete("give zzz", 256).size() == weapons.size(), "a word no weapon starts with offers them all")
	var listed: GSResult = await _ask("list_weapons")
	_check(listed.ok and str(listed.value).contains("knife - "), "list_weapons names them", _said(listed))
	var given: GSResult = await _ask("give knife")
	_check(given.ok and _said(given).contains("given"), "a bare give reaches the owner", _said(given))
	var named: GSResult = await _ask("give_to @me knife")
	_check(named.ok and _said(named).contains("given"), "@me is the owner", _said(named))
	var fittings := source.complete("give knife ", 256)
	_check(fittings.size() > 0, "Tab then offers attachments", str(fittings.size()))
	if fittings.size() > 0:
		var refused: GSResult = await _ask(fittings[0])
		_check(_said(refused).contains("does not fit"), "an attachment that does not fit is said so", _said(refused))


func _said(result: GSResult) -> String:
	return str(result.value) if result.ok else result.error.message


func _owner_checks(game: Object) -> void:
	var bound := await _until(func() -> bool:
		var console: Node = _client.get("host_console")
		return console != null and (console.get("source") as GSConsoleRemote).names().has("bot_quota"), 20.0)
	_check(bound, "the client knows the server's console names")
	if _client.get("host_console") == null:
		return
	await get_tree().create_timer(2.0).timeout
	_check(_players() == BOTS + 1, "joining did not change the bot count", str(_players()))
	var quota: GSResult = await _ask("bot_quota 3")
	var three := await _until(func() -> bool: return _players() == 3, 20.0)
	_check(quota.ok and three, "bot_quota counts the player, as solo does", "%s, %d players" % [quota.ok, _players()])
	# No cap at 64: the loopback server's max_players was 64 and clipped `bot_quota 128` to 64 players.
	for want: int in [128, 200]:
		var many: GSResult = await _ask("bot_quota %d" % want)
		var all := await _until(func() -> bool: return _players() == want, 90.0)
		_check(many.ok and all, "bot_quota %d spawns %d players, the owner included" % [want, want], "%s, %d players" % [many.ok, _players()])
	var back: GSResult = await _ask("bot_quota 3")
	var back_down := await _until(func() -> bool: return _players() == 3, 60.0)
	_check(back.ok and back_down, "and bot_quota 3 brings it back down", "%d players" % _players())
	var hard: GSResult = await _ask("bot_difficulty hard")
	var hard_now: GSResult = await _ask("bot_difficulty")
	_check(hard.ok and str(hard_now.value).contains("hard"), "bot_difficulty reaches the server", str(hard_now.value))
	# The rate set by hand reaches the server and, by HELLO, this client; the auto re-tier lets go of it.
	var slower: GSResult = await _ask("sv_tickrate 44")
	var at_44 := await _until(func() -> bool: return int(game.get("tick_rate")) == 44, 20.0)
	var retier_now: GSResult = await _ask("sv_retier")
	_check(slower.ok and at_44 and str(retier_now.value).contains("0"), "sv_tickrate 44 applies mid-round and holds", "%s, %s Hz, %s" % [slower.ok, game.get("tick_rate"), retier_now.value])
	var faster: GSResult = await _ask("sv_tickrate 66")
	var at_66 := await _until(func() -> bool: return int(game.get("tick_rate")) == 66, 20.0)
	_check(faster.ok and at_66, "and back to 66", "%s, %s Hz" % [faster.ok, game.get("tick_rate")])
	var cheats: GSResult = await _ask("sv_cheats 1")
	var cheats_now: GSResult = await _ask("sv_cheats")
	_check(cheats.ok and str(cheats_now.value).contains("1"), "sv_cheats reaches the server", str(cheats_now.value))
	await _weapon_command_checks()
	var unknown: GSResult = await _ask("no_such_thing_at_all 1")
	_check(not unknown.ok and unknown.error.message != "", "a wrong name is answered with the server's refusal", "" if unknown.ok else unknown.error.message)

	var paused: GSResult = await _ask("host_pause 1")
	await get_tree().create_timer(0.5).timeout
	var still: GSResult = await _ask("host_pause")
	_check(paused.ok and _tick_of(paused) >= 0 and _tick_of(still) == _tick_of(paused), "pause stops the game", "%s | %s" % [paused.value, still.value])
	var resumed: GSResult = await _ask("host_pause 0")
	await get_tree().create_timer(0.5).timeout
	var later: GSResult = await _ask("host_pause")
	_check(resumed.ok and _tick_of(later) > _tick_of(still), "and it runs on when resumed", "%s | %s" % [still.value, later.value])
	_check((_client.get("link") as Object) != null and _players() == 3, "the pause did not drop the player")

	var rows: Array = _client.call("map_menu_rows")
	var lists_mode := false
	for row: Dictionary in rows:
		lists_mode = lists_mode or (str(row["id"]) == "mode:ctf" and bool(row["current"]))
	_check(lists_mode, "the map menu marks the mode the server plays")
	var mode_id := _row("mode:")
	var moded: GSResult = await _client.call("change_from_menu", StringName(mode_id))
	var mode_seen := await _until(func() -> bool:
		var shown: Object = game.get("shown_mode")
		return shown != null and "mode:%s" % shown.get("id") == mode_id, 30.0)
	_check(moded.ok and mode_seen, "a mode picked in the menu is played", "%s %s" % [mode_id, "" if moded.ok else moded.error.message])
	var map_id := _row("map:")
	var beats := [0]
	var wire: Object = (_client.get("host_console") as Node).get("bridge")
	var count_beat := func(_seq: int, done: bool, _good: bool, text: String) -> void:
		if not done and text == "":
			beats[0] += 1
	wire.connect(&"host_replied", count_beat)
	var change_msec := Time.get_ticks_msec()
	var mapped: GSResult = await _client.call("change_from_menu", StringName(map_id))
	wire.disconnect(&"host_replied", count_beat)
	print("  host_change %s answered in %.1f s, %d keep-alive line(s)" % [map_id, (Time.get_ticks_msec() - change_msec) / 1000.0, beats[0]])
	_check(beats[0] >= 1, "the server says it is still changing while it changes", "%d keep-alive lines" % beats[0])
	var map_seen := await _until(func() -> bool:
		return game.get("map") != null and "map:%s" % game.get("map").id == map_id, 60.0)
	_check(mapped.ok and map_seen, "a map picked in the menu is played", "%s %s" % [map_id, "" if mapped.ok else mapped.error.message])
	var alive := await _until(func() -> bool:
		var p: Object = _client.get("player")
		return p != null and bool(p.call("is_alive")), 40.0)
	_check(alive and _players() == 3, "the player and the bots are on the new map", str(_players()))
	var bad: GSResult = await _client.call("change_from_menu", &"map:no_such_map_at_all")
	_check(not bad.ok and bad.error.message != "The server changes the map.", "a map that does not exist is refused with the reason", "" if bad.ok else bad.error.message)


## Where the host got to, and the end of the server child's log: a failure to build, or to see anyone after it, says why.
func _host_state() -> String:
	var host: Node = _client.get_node_or_null("SimHost")
	var parts := PackedStringArray()
	if host == null:
		parts.append("no SimHost node (started and failed, or never started)")
	else:
		var link: Object = host.get("link")
		parts.append("up %s, pid %d, ready file %s, link %s" % [
			str(host.get("up")), int(host.get("_pid")), str(FileAccess.file_exists(str(host.get("_ready_path")))),
			"none" if link == null else ("playing" if bool(link.call("is_playing")) else "not playing")])
	var text := FileAccess.get_file_as_string(FcSimHost.server_log)
	var lines := text.strip_edges().split("\n", false)
	parts.append("server log %s, %d lines, last: %s" % [ProjectSettings.globalize_path(FcSimHost.server_log), lines.size(),
		" | ".join(lines.slice(maxi(lines.size() - 8, 0)))])
	return "; ".join(parts)


func _end() -> void:
	FcSimHost.forced = -1
	FcSimHost.ask_map = ""
	FcSimHost.ask_mode = ""
	if _client != null:
		_client.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
	if _errors != null:
		OS.remove_logger(_errors)
	print("headless_sim_host: %d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


## The engine's errors for an RPC whose node path does not exist on this end. They go to stderr and change no exit code.
class RouteErrors extends Logger:
	var _lock := Mutex.new()
	var _seen := PackedStringArray()

	func _log_error(
		function: String, _file: String, _line: int, code: String, rationale: String,
		_editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]
	) -> void:
		# The message is the rationale under an ERR_FAIL_*_MSG, the code otherwise.
		var text := code + " " + rationale
		if not (text.contains("Node not found") or text.contains("Failed to get path from RPC")):
			return
		_lock.lock()
		_seen.append("%s (%s)" % [text.strip_edges(), function])
		_lock.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass

	func seen() -> PackedStringArray:
		_lock.lock()
		var out := _seen.duplicate()
		_lock.unlock()
		return out

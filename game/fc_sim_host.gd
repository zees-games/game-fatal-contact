extends Node

const FcModes := preload("fc_modes.gd")
const FcPaths := preload("fc_paths.gd")
const FcSimWatch := preload("fc_sim_watch.gd")

## Solo play with the simulation off the render thread (on for the launched game; `-- --sim_host 0` turns it off): starts the solo game as a loopback server process ([code]fc_sim_server.gd[/code]) and joins it,
## so this process only predicts its own player, interpolates the rest from snapshots and draws. See docs/sim-thread.md. A failure at any step leaves [member up] false and the client plays the stock in-process solo game.

const CHANNEL := "arena.sim_host"
const SERVER_SCENE := "res://scenes/fc_sim_server.tscn"
## The user arg that makes a started game the server: the child runs the main scene, which hands over to
## [constant SERVER_SCENE]. A release export refuses a scene path (and `--path`) on its command line.
## Delivered as a pack, the child is the shell that loaded it: [constant SOLO_SERVICE] says what it needs to mount the same packs.
const SERVER_FLAG := "--sim_server"
## The child's own log, so a boot failure can say why; its default log is the parent's file.
const SERVER_LOG := "user://logs/sim_server.log"
## The log the next [method start] writes and the readers read ([constant SERVER_LOG] unless set): a suite names its own, so
## two suites sharing a box's user dir do not read each other's server.
static var server_log := SERVER_LOG
const ANCHOR := "ArenaSimServer"
const HOST_PROOF := "res://addons/gs_game/net/gs_game_host_proof.gd"
## The shell's solo session, duck-typed: one with `sim_child_args()` can start this game again in a second process.
const SOLO_SERVICE := &"gs_solo"
## GameSpice Game's start menu choice, by path: a build with an older gs-game has none.
const START_OPTIONS := "res://addons/gs_game/runtime/gs_game_start_options.gd"
const FcCollisionMode := preload("fc_collision_mode.gd")
const BOOT_LIMIT_SEC := 60.0
const JOIN_LIMIT_SEC := 30.0
## How often the boot and the join are looked at: a coarser step is the average of half of it added to the load, twice.
const POLL_SEC := 0.02
## How long [method stop] waits for the server to quit on its own before killing it. A kill (TerminateProcess on
## Windows, SIGKILL here) loses the log the child still buffers: the owner's sim_server.log stopped at 4096 bytes.
const STOP_WAIT_SEC := 1.5

## Set by a tool before the client loads: 1 on, 0 off, -1 the command line decides.
static var forced := -1
## The map and mode a tool asks for; "" reads `--map` and `--mode` from the command line.
static var ask_map := ""
static var ask_mode := ""
## The `--sim_sections` level a tool asks the server for ("" reads the command line): a bench's `--brain-us 1` sets "1", since the bots think in the server.
static var ask_sections := ""
## Server cvars (`name=value`) a tool asks the child for, as `--cvar` on the command line is (fc_sim_server refuses an unknown name).
static var ask_cvars := PackedStringArray()
## A suite's `--sim_slow_fps` for the server (a server that keeps only that many ticks a second); 0 none.
static var ask_slow_fps := 0
## A suite's `--sim_quiet` level for the child ("" lets [method quiet_level] decide): `2` is the player's game.
static var ask_quiet := ""
## Seconds a suite holds the joined client before it builds: the window a slow machine's 30 s load is, in which the server already sends.
static var hold_joined_sec := 0.0

## The host that is up, for a profile's or a bench's header (FcNetContext); null while none is.
static var live: Node = null

## True once the link is playing on the local server.
var up := false
var link: GSClientLink = null
## What proves to the server that this process started it; "" when the shell has no such proof. Never log it.
var proof := ""
var _pid := -1
var _anchor: Node = null
var _ready_path := ""
var _watch: FcSimWatch = null


## Whether this process is the server a hosted game started ([constant SERVER_FLAG]).
static func is_server_child() -> bool:
	return _arg(SERVER_FLAG) == "1"


## Whether this session is hosted: a second process needs a desktop build. [param launched] is true for the game started as itself, which is hosted unless `--sim_host 0`, `--offline` included (the launchers pass it); a suite or tool that instances the client in its own scene keeps the in-process game it reads, unless it sets [member forced].
## A shell's solo session that can start the child ([method shell_child_args]) counts as launched.
static func wanted(launched: bool = false) -> bool:
	return wanted_for(OS.get_cmdline_user_args(), launched)


## [method wanted] for the given user args.
static func wanted_for(args: PackedStringArray, launched: bool) -> bool:
	if GSPlatform.is_web() or not GSPlatform.has_threads():
		return false
	if GSRegistry.get_service(&"gs_client_link") != null:
		return false
	if forced >= 0:
		return forced == 1
	var index := args.find("--sim_host")
	if index >= 0 and index + 1 < args.size():
		return args[index + 1].to_int() == 1
	return launched or not shell_child_args().is_empty()


## The user args a shell's solo session adds to the child, so it mounts the packs this one did and loads this game; empty when the game was not delivered by one, or the shell cannot start one.
static func shell_child_args() -> PackedStringArray:
	var solo: Object = GSRegistry.get_service(SOLO_SERVICE)
	if solo == null or not solo.has_method(&"sim_child_args"):
		return PackedStringArray()
	var got: Variant = solo.call(&"sim_child_args")
	if got is PackedStringArray:
		return got as PackedStringArray
	return PackedStringArray()


## GameSpice Profiler's GSProfilerCompanion, loaded by path; null on an addon copy without it.
static func profiler_companion() -> GDScript:
	const PATH := "res://addons/gs_profiler/runtime/gs_profiler_companion.gd"
	var script: GDScript = load(PATH) if ResourceLoader.exists(PATH) else null
	if script == null or not script.get_script_method_list().any(func(m: Dictionary) -> bool: return m.name == "attach"):
		return null
	return script


## `-d` for the server process when this one can time GDScript functions, so its report does too.
static func _profiler_args() -> PackedStringArray:
	var companion := profiler_companion()
	return PackedStringArray() if companion == null else companion.call(&"child_args") as PackedStringArray  # perf-lint: allow dynamic_call (once per server launch; the addon is loaded by path)


## [constant SERVER_SCENE] where this copy of the game is: under its pack's mount when delivered.
static func server_scene() -> String:
	return FcPaths.rebase(SERVER_SCENE)


## Starts the server with a secret only it and this process know, so the player who started it may edit its workbench and
## maps ([code]GSGameHostProof[/code], gs-game 84). By path: an older shell starts the server without one, and solo plays as before.
func _start_process(path: String, args: PackedStringArray, log_path: String) -> void:
	proof = ""
	_watch = FcSimWatch.new()
	_watch.name = "Watch"
	add_child(_watch)
	if not ResourceLoader.exists(HOST_PROOF):
		_pid = _watch.launch(path, args, log_path)
		return
	# The addon's own start_process makes a process without pipes, so its secret is handed over here.
	var names := (load(HOST_PROOF) as GDScript).get_script_constant_map()
	var secret := Crypto.new().generate_random_bytes(int(names["BYTES"])).hex_encode()
	OS.set_environment(str(names["ENV"]), secret)
	_pid = _watch.launch(path, args, log_path)
	OS.unset_environment(str(names["ENV"]))
	proof = secret if _pid > 0 else ""


func start(bots: int) -> GSResult:
	if not ResourceLoader.exists(server_scene()):
		return GSResult.fail(GSError.CODE_UNSUPPORTED, "the server scene is not in this build")
	var port := _free_port()
	if port <= 0:
		return GSResult.fail(GSError.CODE_INVALID, "no free loopback port")
	_ready_path = ProjectSettings.globalize_path("user://sim_host_%d.ready" % port)
	if FileAccess.file_exists(_ready_path):
		var _gone := DirAccess.remove_absolute(_ready_path)
	var log_path := ProjectSettings.globalize_path(server_log)
	var args := PackedStringArray(["--headless", "--log-file", log_path])
	# An editor binary runs whatever project it is pointed at; an export carries its own and refuses `--path`.
	var project := ProjectSettings.globalize_path("res://")
	if project != "" and not OS.has_feature("template"):
		args.append_array(["--path", project])
	args.append_array(_profiler_args())
	args.append_array(["--", SERVER_FLAG, "1", "--port", str(port), "--bots", str(bots),
		"--ready", _ready_path])
	args = _forward_flags(args)
	var quiet := quiet_level(forced, _arg("--sim_tick_raw") != "" or _arg("--sim_bench_sec") != "", ask_quiet)
	if quiet != "":
		args.append_array(["--sim_quiet", quiet])
	args.append_array(shell_child_args())
	_start_process(OS.get_executable_path(), args, log_path)
	if _pid <= 0:
		return GSResult.fail(GSError.CODE_INVALID, "the server process did not start")
	raise_priority(_pid)

	var t := 0.0
	while not FileAccess.file_exists(_ready_path) and t < BOOT_LIMIT_SEC:
		if not OS.is_process_running(_pid):
			_watch.finish()
			var why := _watch.exit_reason()
			_pid = -1
			return GSResult.fail(GSError.CODE_INVALID, "the server process exited while booting (%s)" % why)
		await get_tree().create_timer(POLL_SEC).timeout
		t += POLL_SEC
	if not FileAccess.file_exists(_ready_path):
		stop()
		return GSResult.fail(GSError.CODE_INVALID, "the server did not come up in time")

	link = GSClientLink.new()
	link.name = "Server"
	link.transport_preference = "udp"
	# RPCs address a node by path: the link sits where the server's own node does, `/root/ArenaSimServer/Server`.
	_anchor = Node.new()
	_anchor.name = ANCHOR
	get_tree().root.add_child(_anchor)
	_anchor.add_child(link)
	var asked: GSResult = await link.connect_to_server("127.0.0.1:%d" % port)
	if not asked.ok:
		stop()
		return asked
	t = 0.0
	while not link.is_playing() and t < JOIN_LIMIT_SEC:
		await get_tree().create_timer(POLL_SEC).timeout
		t += POLL_SEC
	if not link.is_playing():
		stop()
		return GSResult.fail(GSError.CODE_INVALID, "never joined the local server")
	if hold_joined_sec > 0.0:
		await get_tree().create_timer(hold_joined_sec).timeout
	up = true
	live = self
	_watch.watch(link)
	return GSResult.success({"port": port, "pid": _pid, "boot_sec": t})


## The child's `--sim_quiet` level: a player's game gets `2` (the report lines stay out of the log except SIM_HOST_NATIVE, SIM_HOST_TICK and
## SIM_HOST_PACE, the windows a run on the owner's machine is analysed from; the rest is bench output); a tool ([param tool_forced] 1) or a
## bench ([param bench]: raw ticks or a timed run) reads every line, so "". [param asked] overrides.
static func quiet_level(tool_forced: int, bench: bool, asked: String = "") -> String:
	if asked != "":
		return asked
	return "" if tool_forced == 1 or bench else "2"


## The PowerShell command that lifts process [param pid] to AboveNormal, or "" off Windows.
## A child starts at the client's priority, and on Windows a 16-bot render client's threads then
## win the cores from the 66 Hz sim; AboveNormal needs no rights and leaves the desktop responsive.
static func priority_command(pid: int, os_name: String) -> String:
	if os_name != "Windows" or pid <= 0:
		return ""
	return "(Get-Process -Id %d).PriorityClass = 'AboveNormal'" % pid


## Raises the sim host child's priority (Windows only; a failure leaves the default, nothing else depends on it).
static func raise_priority(pid: int) -> void:
	var command := priority_command(pid, OS.get_name())
	if command != "":
		var _started := OS.create_process("powershell", ["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", command])


## The launch flags this process was given that the server child takes too, appended to [param args].
func _forward_flags(args: PackedStringArray) -> PackedStringArray:
	var map := asked_map_id()
	var mode := ask_mode if ask_mode != "" else _arg("--mode")
	if map != "":
		args.append_array(["--map", map])
	if mode != "":
		args.append_array(["--mode", mode])
	var bot_threads := _arg("--bot_threads")
	if bot_threads != "":
		args.append_array(["--bot_threads", bot_threads])
	# The child's Windows process settings and native timer (both on by default): `--sim_process_qos 0` on the game's own
	# command line keeps the path before gs-sim's apply_process_qos (2 asks above normal), `--sim_native_timer 0` the engine's pacing.
	for flag in ["--sim_process_qos", "--sim_native_timer", "--sim_pace_catchup"]:
		if _arg(flag) != "":
			args.append_array([flag, _arg(flag)])
	var load_us := _arg("--sim_load_us")
	if load_us != "":
		args.append_array(["--sim_load_us", load_us])
	var slow_fps := _arg("--sim_slow_fps")
	if slow_fps == "" and ask_slow_fps > 0:
		slow_fps = str(ask_slow_fps)
	if slow_fps != "":
		args.append_array(["--sim_slow_fps", slow_fps])
	var sim_sections := _arg("--sim_sections")
	if sim_sections == "":
		sim_sections = ask_sections
	if sim_sections != "":
		args.append_array(["--sim_sections", sim_sections])
	# The rig's and the arsenal's phase clocks (pw_*, pa_*), read by fc_sim_server only when asked.
	var weapon_phases := _arg("--sim_weapon_phases")
	if weapon_phases != "":
		args.append_array(["--sim_weapon_phases", weapon_phases])
	var slow_tick := _arg("--sim_slow_tick")
	if slow_tick != "":
		args.append_array(["--sim_slow_tick", slow_tick])
	# gs-bot's native mind on the server (perf_bench's `--brain-native` names the same switch).
	var brain_native := _arg("--bot_native_brain")
	if brain_native == "":
		brain_native = _arg("--brain-native")
	if brain_native != "":
		args.append_array(["--bot_native_brain", brain_native])
	# gs-sim's native bot loop on the server (perf_bench's `--native-loop` names the same switch).
	var native_loop := _arg("--bot_native_loop")
	if native_loop == "":
		native_loop = _arg("--native-loop")
	if native_loop != "":
		args.append_array(["--bot_native_loop", native_loop])
	# `--cvar name=value` (repeatable): a server cvar for a bench A/B of one setting (fc_sim_server applies them).
	var user := OS.get_cmdline_user_args()
	for k in user.size() - 1:
		if user[k] == "--cvar":
			args.append_array(["--cvar", user[k + 1]])
	for pair in ask_cvars:
		args.append_array(["--cvar", pair])
	return args


## Ends the server process and drops the link; safe to call twice.
func stop() -> void:
	up = false
	if live == self:
		live = null
	if _watch != null and is_instance_valid(_watch):
		_watch.stand_down()
	if link != null and is_instance_valid(link):
		# On quit this runs from _exit_tree after the link has left the tree, where its `multiplayer` is null and
		# disconnect_from_server raised a script error; the server process is killed below either way.
		if link.is_inside_tree() and link.is_playing():
			link.disconnect_from_server("done")
	link = null
	if _anchor != null and is_instance_valid(_anchor):
		_anchor.queue_free()
	_anchor = null
	_end_child()
	if _ready_path != "" and FileAccess.file_exists(_ready_path):
		var _gone := DirAccess.remove_absolute(_ready_path)


func _exit_tree() -> void:
	stop()


## The file that asks the server started with `--ready ready_path` to quit; it polls for it ([code]FcSimServer[/code]).
static func stop_path(ready_path: String) -> String:
	return "" if ready_path == "" else ready_path + ".stop"  # perf-lint: allow string_build once per server start and stop


## Asks the child to quit, so it closes (and so flushes) its log, and kills it only if it is still running after
## [constant STOP_WAIT_SEC]. Blocks: stop() also runs from _exit_tree, where nothing can be awaited.
static func _stop_child(pid: int, ask_path: String) -> void:
	var asked := false
	if ask_path != "":
		var f := FileAccess.open(ask_path, FileAccess.WRITE)
		if f != null:
			f.close()
			asked = true
	var waited_ms := 0
	while asked and OS.is_process_running(pid) and waited_ms < int(STOP_WAIT_SEC * 1000.0):
		OS.delay_msec(20)
		waited_ms += 20
	if OS.is_process_running(pid):
		var _killed := OS.kill(pid)
	if asked and FileAccess.file_exists(ask_path):
		var _gone := DirAccess.remove_absolute(ask_path)


# hot-script: ends the server process once, from stop(), never per frame
func _end_child() -> void:
	if _pid > 0:
		_stop_child(_pid, stop_path(_ready_path))
		_pid = -1
	if _watch != null and is_instance_valid(_watch):
		_watch.finish()


## A port free for both of the server's sockets (TCP and UDP): asked of the OS, then released for the child.
static func _free_port() -> int:
	for attempt in 8:
		var tcp := TCPServer.new()
		if tcp.listen(0, "127.0.0.1") != OK:
			continue
		var port := tcp.get_local_port()
		tcp.stop()
		var udp := PacketPeerUDP.new()
		var bound := udp.bind(port, "127.0.0.1") == OK
		udp.close()
		if bound:
			return port
	return 0


## The map the server child is started on: the tool's ask, else `--map`, else the shell's solo start map
## ([method solo_start_map]: the site's "Play map", which the in-process game switches to itself); "" leaves it to the server.
static func asked_map_id() -> String:
	if ask_map != "":
		return ask_map
	var flag := _arg("--map")
	return flag if flag != "" else solo_start_map()


## The shell's solo start map (`?map=`, `--solo-map`, read duck-typed off [constant SOLO_SERVICE]), or "" outside
## one, without one or when it is not a map id.
static func solo_start_map() -> String:
	var solo: Object = GSRegistry.get_service(SOLO_SERVICE)
	var id := str(solo.get(&"start_map")) if solo != null and &"start_map" in solo else ""
	if id == "" and ResourceLoader.exists(START_OPTIONS):
		id = str(load(START_OPTIONS).start_map())
	return id if RegEx.create_from_string("^[a-z0-9][a-z0-9_-]{0,63}$").search(id) != null else ""


## The mode the start menu chose, when this game has it; else [param fallback].
# hot-script: read when a match opens, never per tick
static func start_mode(fallback: StringName = FcModes.DEFAULT_ID) -> StringName:
	var mode: StringName = load(START_OPTIONS).start_mode() if ResourceLoader.exists(START_OPTIONS) else &""
	return mode if mode != &"" and FcModes.by_id(mode) != null else fallback


## Puts the mode (else [param mode]), the match limits and "Allow vehicles" the start menu chose on [param game], before it is set up. A server has them as console
## variables; solo has no console, so both take them here.
# hot-script: runs once, when a match opens
static func apply_start(game: Object, mode: StringName) -> void:
	game.set(&"mode_id", start_mode(mode))  # perf-lint: allow dynamic_call once per match
	if not ResourceLoader.exists(START_OPTIONS):
		return
	var chosen: Dictionary = load(START_OPTIONS).values()  # perf-lint: allow all read once, before the match is set up
	if chosen.has("fc_scorelimit"):
		game.set(&"score_limit", maxi(int(chosen["fc_scorelimit"]), 0))  # perf-lint: allow dynamic_call once per match
	if chosen.has("fc_timelimit"):
		game.set(&"time_limit_sec", maxf(float(chosen["fc_timelimit"]), 0.0))  # perf-lint: allow dynamic_call once per match
	if chosen.has("fc_vehicles"):
		game.set(&"vehicles_on", chosen["fc_vehicles"] in [true, 1.0, "1"])  # perf-lint: allow dynamic_call once per match
		game.call(&"sync_vehicles")  # perf-lint: allow dynamic_call once per match
	# A server gets this one as its console variable; only an in-process solo game has its rules already.
	var blocking: Object = game.get(&"noblock")  # perf-lint: allow dynamic_call once per match
	if blocking != null and chosen.has("mp_playercollision"):
		FcCollisionMode.set_on(blocking.get(&"rules"), str(chosen["mp_playercollision"]))  # perf-lint: allow all once per match
	# Module cvars, not config fields: the module takes its cvars' defaults from these (fc_respawn_cvars.gd).
	var delay: Object = game.get(&"respawn_delay")  # perf-lint: allow dynamic_call once per match
	for team in range(1, 9):
		var key := "fc_respawn_min_team%d" % team  # perf-lint: allow string_build once per match
		if delay != null and chosen.has(key):
			(delay.get(&"team_min") as Dictionary)[team] = maxf(float(chosen[key]), 0.0)  # perf-lint: allow all once per match
	var ctf: Object = game.get(&"ctf_rules")  # perf-lint: allow dynamic_call once per match
	if ctf != null and chosen.has("fc_ctf_capturelimit"):
		ctf.set(&"capture_limit", maxi(int(chosen["fc_ctf_capturelimit"]), 0))  # perf-lint: allow dynamic_call once per match


static func _arg(flag: String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(flag)
	return args[index + 1] if index >= 0 and index + 1 < args.size() else ""


## In the child: the secret of the client that started it ([method _start_process]); never logged.
static func take_proof() -> String:
	if not ResourceLoader.exists(HOST_PROOF):
		return ""
	return str((load(HOST_PROOF) as GDScript).call(&"take"))

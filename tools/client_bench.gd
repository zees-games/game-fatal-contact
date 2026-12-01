extends Node

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcContent := preload("../game/fc_content.gd")
const FcModule := preload("../game/fc_module.gd")
const LoopbackServer := preload("loopback_server.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const FcFrameProbe := preload("../game/fc_frame_probe.gd")
const StallRecorder := preload("stall_recorder.gd")
const FrameProfile := preload("frame_profile.gd")

## gs-net's lossy UDP relay, by path (it has no class_name): the latency simulator.
const Relay := preload("res://addons/gs_net/testing/gs_net_udp_relay.gd")

## What a CONNECTED client's frame costs, and whether the round trip changes it: the real
## client (`fc.tscn`) in this process, a dedicated Fatal Contact server with hunting bots in a
## second one, and gs-net's relay between them adding a delay each way.
##
## [codeblock]
## godot --headless --path . res://tools/client_bench.tscn -- --bots 3 --delay 30 --seconds 15
## godot --headless --path . res://tools/client_bench.tscn -- --delay 30 --burn 20   # a slow device
## xvfb-run -a godot --path . res://tools/client_bench.tscn -- --delay 30            # with drawing
## ... -- --stall   the frames around the loading cover instead (load_stall's connected twin)
## ... -- --profile the slowest frames split per system and per processing node (frame_profile.gd)
## [/codeblock]
##
## `--delay` is milliseconds EACH WAY (so 30 is a 60 ms round trip). `--burn MS` spends MS of
## wall time in every frame's `_process` before the client runs, which is what a device whose
## script runs several times slower than this one does to the loop: the question this tool
## exists for is whether a slow frame makes the next one slower (more physics steps, a longer
## input lead, longer replays), which a fast headless frame can never show.
##
## Why two processes: the server's tick in the same process would be in every number the
## client is judged by. The server is this scene again with `--role server`, killed at the end.
## It asserts nothing; it prints one summary.

const PORT := 27198

var _role := "client"
var _bots := 3
var _delay := 30.0
var _jitter := 0.0
var _seconds := 15.0
var _burn_ms := 0.0
var _port := PORT
var _map := "dm_box"
var _startup_s := 6.0
var _mode := "ffa"
const WALL_DRIVER := preload("res://examples/wall_route_driver.gd")

var _play := false
## `--wallrun` (needs a map with wall routes, dm_atrium): the server puts the client's player at the start of the first wall route every few seconds and the client's pilot drives the route
## (the run, the slide, the jump onto the wall) instead of wandering, so the mismatch check covers a predicted wall run. An earlier "0 mismatches" ran on dm_box, which has none.
var _wallrun := false
## The server game's tick rate. 60 is gs-server's default `sv_tickrate`; 64 is FcGame's.
var _tick := FcContent.TICK_RATE

var _server_pid := -1
var _relay = null
var _client: Node = null
## `--json`: the numbers perf_budget.sh compares, printed as one `PERF {...}` line.
var _json := false
var _t_load0 := 0
var _gate_open_s := -1.0
var _rec: RefCounted = null
## `--fine 0`: no remote-present laps (r_pose, r_held, r_tag, r_anim) on the STAGES line, to measure without their clock reads.
var _fine := true


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i in range(args.size() - 1):
		match args[i]:
			"--role": _role = args[i + 1]
			"--bots": _bots = int(args[i + 1])
			"--delay": _delay = float(args[i + 1])
			"--jitter": _jitter = float(args[i + 1])
			"--seconds": _seconds = float(args[i + 1])
			"--burn": _burn_ms = float(args[i + 1])
			"--port": _port = int(args[i + 1])
			"--map": _map = args[i + 1]
			"--mode": _mode = args[i + 1]
			"--tick": _tick = int(args[i + 1])
			"--startup": _startup_s = float(args[i + 1])
			"--fine": _fine = args[i + 1] != "0"
	_play = "--play" in args
	_wallrun = "--wallrun" in args
	_json = "--json" in args
	GSLog.set_level(GSLog.Level.ERROR)
	var _scratch := FcPresentation.use_scratch_settings("client_bench_" + _role)
	if _role == "server":
		_serve.call_deferred()
	else:
		_run.call_deferred()


# --- The server process ---------------------------------------------------------

func _serve() -> void:
	var data := "user://client_bench_server"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(data))
	var game := FcGame.new()
	game.name = "Arena"
	game.tick_rate = _tick
	game.score_limit = 0
	game.time_limit_sec = 0.0
	game.warmup_sec = 0.0
	game.headless = true
	game.mode_id = StringName(_mode)
	game.register_service = true
	add_child(game)
	var map: FcMap = FcMap.by_id(StringName(_map))
	var _set := game.setup(map if map != null else FcMap.dm_box())

	var config := LoopbackServer.config("client bench", _port, data, "error", 256)
	var server := await LoopbackServer.boot(self, config, "client_bench server")
	if server == null:
		get_tree().quit(1)
		return
	var module := server.modules.get_module("arena") as FcModule
	var quota: GSBotQuota = module.get("_bot_quota")
	if quota != null and quota.mode_cvar != null:
		# "off" is wanted = 0: the quota removes every bot a second later (arena-128-scale-1).
		quota.mode_cvar.force_set("fixed")
		quota.quota_cvar.force_set(str(_bots))
		quota.empty_cvar.force_set("1")
	for i in _bots:
		var _id: int = module.bridge.add_bot("Bot %d" % (i + 1))
	if _wallrun:
		_feed_wall_routes(game, module)
	print("client_bench server: ready on %d (enet %d) with %d bots" % [_port, config.effective_enet_port(), _bots])
	_report_server(module.net)


## `--wallrun`, server side: every 7 s sends each human player to the start of the map's first
## wall route, facing along it.
func _feed_wall_routes(game: FcGame, module: Object) -> void:
	if game.map.wall_routes.is_empty():
		printerr("client_bench: --wallrun needs a map with wall routes (dm_atrium)")
		return
	var driver = WALL_DRIVER.new(game.map.wall_routes[0], &"walls")
	while true:
		await get_tree().create_timer(7.0).timeout
		# The bridge's peer table holds the humans only; the bots have no peer.
		for id in module.bridge.get("_players_by_peer").values():
			var player = game._players.get(id)
			if player != null:
				player.controller.teleport(driver.start, driver.yaw, 0.0)


## Every 5 s: the server's real tick rate against its declared one, what a tick costs
## (gs-net's server counters), snapshots and bytes a second per client, entity count.
func _report_server(net: GSNetManager) -> void:
	var last: Dictionary = net.perf_counters()
	var t0 := Time.get_ticks_usec()
	while true:
		await get_tree().create_timer(5.0).timeout
		var now: Dictionary = net.perf_counters()
		var secs := (Time.get_ticks_usec() - t0) / 1.0e6
		var ticks := maxi(1, int(now[&"server_ticks"]) - int(last[&"server_ticks"]))
		var peers := PackedStringArray()
		for peer in net.budget.peer_ids():
			var d := net.budget.describe_peer(peer)
			peers.append("%d B/s %d pkt/s" % [int(d.get("bytes_per_sec", 0)), int(d.get("packets_per_sec", 0))])
		print("server: %.1f ticks/s (declared %d, engine %d Hz) | sim %.3f ms/tick send %.3f ms/tick | snapshot every %d ticks | entities %d | peers %s" % [
			ticks / secs, net.config.tick_rate, Engine.physics_ticks_per_second,
			(int(now[&"server_sim_usec"]) - int(last[&"server_sim_usec"])) / 1000.0 / ticks,
			(int(now[&"server_send_usec"]) - int(last[&"server_send_usec"])) / 1000.0 / ticks,
			net.config.ticks_per_snapshot(), net.registry.all().size(), ", ".join(peers)])
		last = now
		t0 = Time.get_ticks_usec()


# --- The client process ---------------------------------------------------------

## Burns wall time at the top of every frame, before anything of the client's runs.
class Burner extends Node:
	var ms := 0.0

	func _process(_delta: float) -> void:
		if ms <= 0.0:
			return
		var until := Time.get_ticks_usec() + int(ms * 1000.0)
		while Time.get_ticks_usec() < until:
			pass


## `--play`: a player rather than a statue. Runs, strafes, turns, jumps, mostly holds the trigger and swaps weapons now and then, so the bots
## have a moving target that shoots back and prediction covers firing, reloads, switches, damage, deaths and respawns.
class Pilot extends Node:
	## Set (with `client`) by `--pilot-view sweep`: the look is driven round the whole compass instead of the mouse sway, which parks the camera on one wall.
	var sweep := false
	var client: Node = null
	## Set by `--pilot-view tour`: the player is put at each of the map's spawn points in turn (`tour_every` s apiece), the sweep look on, so the camera sees every district and not only the spawn area.
	var tour: Array[Vector3] = []
	var tour_every := 4.0
	var _stop := -1
	var _t := 0.0
	var _rng := RandomNumberGenerator.new()
	var _next := 0.0

	func _ready() -> void:
		_rng.seed = 20261017
		Input.action_press(&"gs_fps_forward")
		Input.action_press(&"arena_fire")

	func _process(delta: float) -> void:
		_t += delta
		if not tour.is_empty() and int(_t / tour_every) != _stop:
			_stop = int(_t / tour_every)
			var me: Variant = client.get("player") if client != null else null
			if me != null and me.controller != null:
				var at := tour[_stop % tour.size()]
				me.controller.teleport(at + Vector3.UP * 0.2, me.controller.state.yaw, me.controller.state.pitch)
		var sampler: Variant = client.get("_sampler") if sweep and client != null else null
		if sampler != null:
			# A full turn about every 8 s with a slow wobble (degrees), so the walk loops wide and the gaze crosses open ground, as a player's does.
			sampler.look_at_angles(rad_to_deg(_t * 0.8 + 1.5 * sin(_t * 0.13)), sin(_t * 0.4) * 7.0)
		else:
			var turn := InputEventMouseMotion.new()
			turn.relative = Vector2(sin(_t * 0.7) * 6.0, sin(_t * 1.3) * 1.5)
			Input.parse_input_event(turn)
		if _t < _next:
			return
		_next = _t + _rng.randf_range(0.3, 1.2)
		for a: StringName in [&"gs_fps_left", &"gs_fps_right", &"gs_fps_jump"]:
			Input.action_release(a)
		match _rng.randi_range(0, 5):
			0: Input.action_press(&"gs_fps_left")
			1: Input.action_press(&"gs_fps_right")
			2: Input.action_press(&"gs_fps_jump")
			3:
				if _rng.randf() < 0.5:
					Input.action_release(&"arena_fire")
				else:
					Input.action_press(&"arena_fire")
			4:
				var wheel := InputEventMouseButton.new()
				wheel.button_index = MOUSE_BUTTON_WHEEL_UP if _rng.randf() < 0.5 else MOUSE_BUTTON_WHEEL_DOWN
				wheel.pressed = true
				Input.parse_input_event(wheel)


## `--pilot-view fixed` (the perf gate's view): what is drawn is the bench's, not the fight's. After the game wrote the
## player's camera this frame, it is put at each of `stops` in turn at eye height, turning one level circle per stop,
## so draws and objects repeat run to run (the seeded pilot's own camera follows the fight and swung 2x). The pilot
## still plays: its prediction, shots and deaths cost what they did. One pass takes `cycle` s, the recording's length,
## so a recording sees every stop and heading once whatever phase it starts at. Runs last (process_priority).
class FixedView extends Node:
	const EYE := 1.6
	## Golden angle (radians): each stop starts its turn on a different heading.
	const START_STEP := 2.39996
	var client: Node = null
	var stops: Array[Vector3] = []
	var cycle := 60.0
	var _t := 0.0

	func _process(delta: float) -> void:
		_t += delta
		var me: Variant = client.get("player") if client != null else null
		if me == null or stops.is_empty():
			return
		var cam: Camera3D = me.get("camera")
		if cam == null or not cam.is_inside_tree():
			return
		var k := fposmod(_t, cycle) * stops.size() / cycle
		var i := mini(int(k), stops.size() - 1)
		var yaw := TAU * (k - i) + START_STEP * i
		cam.global_transform = Transform3D(Basis(Vector3.UP, yaw), stops[i] + Vector3.UP * EYE)
		if not cam.current:
			cam.current = true


## `--wallrun`, client side: drives the route the server keeps putting the player at, through
## the real input actions and the look sampler, so the prediction runs it as a player's would.
class WallPilot extends Node:
	var _client: Node
	var _driver: Variant
	var _route: Dictionary
	var _far := true

	func _init(client: Node, route: Dictionary) -> void:
		_client = client
		_route = route
		_driver = WALL_DRIVER.new(route, &"walls")

	func _process(delta: float) -> void:
		var player = _client.get("player")
		var sampler = _client.get("_sampler")
		if player == null or sampler == null or player.controller == null:
			return
		var c: GSFpsController = player.controller
		var at: Vector3 = c.state.position
		var d := Vector2(at.x - _driver.start.x, at.z - _driver.start.z).length()
		if d > 2.0:
			_far = true
		elif d < 0.6 and _far:
			_far = false
			_driver = WALL_DRIVER.new(_route, &"walls")
		sampler.look_at_angles(_driver.yaw, 0.0)
		var cmd: GSFpsCommand = _driver.next(c.state)
		_press(&"gs_fps_forward", cmd.move.y > 0.0)
		_press(&"gs_fps_jump", cmd.buttons & GSFpsCommand.BUTTON_JUMP != 0)
		_press(&"gs_fps_crouch", cmd.buttons & GSFpsCommand.BUTTON_CROUCH != 0)
		_press(&"gs_fps_sprint", cmd.buttons & GSFpsCommand.BUTTON_SPRINT != 0)

	func _press(action: StringName, on: bool) -> void:
		if on:
			Input.action_press(action)
		else:
			Input.action_release(action)


## Starts the server process and gives it time to load; false (and quits) when it cannot start.
func _start_server() -> bool:
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"res://tools/client_bench.tscn", "--", "--role", "server", "--port", str(_port),
		"--bots", str(_bots), "--map", _map, "--mode", _mode, "--tick", str(_tick)])
	if _wallrun:
		args.append("--wallrun")
	_server_pid = OS.create_process(OS.get_executable_path(), args)
	if _server_pid <= 0:
		printerr("client_bench: could not start the server")
		get_tree().quit(1)
		return false
	await get_tree().create_timer(_startup_s).timeout
	return true


## Waits (at most 40 s) for the pilot's player to be alive with a synced clock.
func _wait_until_playing() -> void:
	var t := 0.0
	while t < 40.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
		var p = _client.get("player")
		var net = _client.get("net")
		if p != null and p.is_alive() and net != null and net.clock.is_synced() and (not _json or _gate_open_s >= 0.0):
			break


func _run() -> void:
	if not await _start_server():
		return

	_relay = Relay.new()
	_relay.seed = 20261016
	_relay.up.configure(0.0, _delay, _jitter)
	_relay.down.configure(0.0, _delay, _jitter)
	var relayed: GSResult = _relay.start(0, "127.0.0.1", _port)
	if not relayed.ok:
		return _fail("relay: %s" % relayed.error)

	var link := GSClientLink.new()
	link.name = "Server"
	link.player_name = "Bench"
	link.transport_preference = "udp"
	link.udp_address = "127.0.0.1:%d" % _relay.port()
	add_child(link)
	link.connect_to_server("127.0.0.1:%d" % _port)
	var t := 0.0
	while not link.is_playing() and t < 30.0:
		await get_tree().create_timer(0.25).timeout
		t += 0.25
	if not link.is_playing():
		return _fail("never connected")

	var burner := Burner.new()
	burner.ms = _burn_ms
	burner.process_priority = -1000
	add_child(burner)

	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("mouse_capture_override", true)
	var stall: RefCounted = null
	if "--stall" in OS.get_cmdline_user_args() or _json:
		stall = StallRecorder.new()
		stall.start(get_tree())
		_rec = stall
	_t_load0 = Time.get_ticks_usec()
	add_child(_client)
	var open_gate: Object = _client.get("gate")
	if _json and open_gate != null:
		var _o := open_gate.connect(&"opened", func() -> void: _gate_open_s = (Time.get_ticks_usec() - _t_load0) / 1.0e6)
	if stall != null and not _json:
		stall.watch(_client.get("gate"))
		t = 0.0
		while stall.open_seconds() < 3.0 and t < 60.0:
			await get_tree().process_frame
			t += get_process_delta_time()
		stall.stop()
		for line in stall.lines(2.0):
			print(line)
		link.disconnect_from_server("done")
		_finish(0)
		return
	if _json and stall != null:
		stall.watch(_client.get("gate"))
	await _wait_until_playing()
	# `--raw-input`: predict on the sampled command rather than the one the wire carries
	# (GSNetConfig.predict_wire_input), to measure what the rounding is worth.
	var client_net = _client.get("net")
	if "--raw-input" in OS.get_cmdline_user_args() and client_net != null and "predict_wire_input" in client_net.config:
		client_net.config.predict_wire_input = false
	if not _start_pilot():
		return
	_watch_wall_runs()
	# Settle: the first seconds are loading and the clock finding its lead.
	await get_tree().create_timer(3.0).timeout
	Engine.max_fps = 0
	_switch_off()
	_hide()
	await _measure()
	await _record_seq()
	_run_rest(link)


## False after `_fail`: `--wallrun` on a map without wall routes.
func _start_pilot() -> bool:
	# After the client, whose bindings register the actions the pilot presses.
	if _wallrun:
		var wall_map: FcMap = FcMap.by_id(StringName(_map))
		if wall_map == null or wall_map.wall_routes.is_empty():
			_fail("--wallrun needs a map with wall routes, e.g. --map dm_atrium")
			return false
		var wall_pilot := WallPilot.new(_client, wall_map.wall_routes[0])
		wall_pilot.process_priority = -999
		add_child(wall_pilot)
	elif _play:
		var pilot := Pilot.new()
		pilot.process_priority = -999
		add_child(pilot)
	return true


func _record_seq() -> void:
	# `--seq PATH`: after the numbers, 16 frames of the play into "PATH" (a "<case>.seq" dir) for the QA post's clip.
	var seq_at := OS.get_cmdline_user_args().find("--seq")
	if seq_at >= 0 and seq_at + 1 < OS.get_cmdline_user_args().size():
		OS.set_environment("GS_SHOT_FRAMES", "16")
		var seq_dir := ProjectSettings.globalize_path("res://").path_join(OS.get_cmdline_user_args()[seq_at + 1])
		await GSShotSeq.new().record(get_tree(), seq_dir.trim_suffix(".seq") + ".png")


func _run_rest(link: GSClientLink) -> void:
	link.disconnect_from_server("done")
	_finish(0)


## `--off a,b`: stops `_process` and `_physics_process` on every node whose script path
## contains one of the names (`physics_server` stops the physics server itself), so a
## piece's cost is the drop in the numbers. A measurement aid; the client misbehaves.
func _switch_off() -> void:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--off")
	if at < 0 or at + 1 >= args.size():
		return
	var names := args[at + 1].split(",")
	if names.has("physics_server"):
		PhysicsServer3D.set_active(false)
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		var path := str(nd.get_script().resource_path) if nd.get_script() != null else ""
		for name_part in names:
			if path != "" and path.contains(name_part):
				nd.set_process(false)
				nd.set_physics_process(false)


## `--hide a,b`: render ablation. `shadow` turns off every light's shadow, `light:<Name>`
## hides lights whose node name contains Name, `viewports` stops every SubViewport,
## `canvas` hides every CanvasLayer (the HUD), `node:<Name>` hides Node3Ds whose name contains Name. The drop in draws and objects is
## that piece's share.
func _hide() -> void:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--hide")
	if at < 0 or at + 1 >= args.size():
		return
	var names := args[at + 1].split(",")
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		for want in names:
			if want == "shadow" and nd is Light3D:
				(nd as Light3D).shadow_enabled = false
			elif want.begins_with("light:") and nd is Light3D and String(nd.name).contains(want.substr(6)):
				(nd as Light3D).visible = false
			elif want == "viewports" and nd is SubViewport:
				(nd as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
			elif want == "canvas" and nd is CanvasLayer:
				(nd as CanvasLayer).visible = false
			elif want.begins_with("node:") and nd is Node3D and String(nd.name).contains(want.substr(5)):
				(nd as Node3D).visible = false
	print("hidden: ", names)


## `--mismatches`: every reconcile the prediction missed, by how far, so a run can tell
## rounding (under 2 cm) from a real disagreement and a teleport (a respawn).
var _mm_seen := -1
var _mm_rows: Array = []


func _note_mismatch(last: Dictionary) -> void:
	if last.is_empty() or int(last["tick"]) == _mm_seen:
		return
	_mm_seen = int(last["tick"])
	var a: Variant = last["predicted"]
	var b: Variant = last["received"]
	var d := -1.0
	if a is Vector3 and b is Vector3:
		d = (a as Vector3).distance_to(b as Vector3)
	var p = _client.get("player")
	_mm_rows.append([_mm_seen, String(last["property"]), d, p != null and p.is_alive(), a, b])


## Counts the pilot's wall-run entries and the frames it was running in, so a mismatch result
## says whether the run was ever exercised. Printed with the mismatches.
var _wall_entries := 0
var _wall_frames := 0


func _watch_wall_runs() -> void:
	var p = _client.get("player")
	if p == null or p.get("controller") == null:
		return
	p.controller.wall_run_changed.connect(func(on: bool) -> void:
		if on:
			_wall_entries += 1)


func _print_mismatches() -> void:
	print("  wall-run entries %d, frames running %d" % [_wall_entries, _wall_frames])
	var buckets := {"<2cm": 0, "2-10cm": 0, "10cm-1m": 0, ">1m": 0, "other": 0}
	var by_prop := {}
	for r in _mm_rows:
		by_prop[r[1]] = int(by_prop.get(r[1], 0)) + 1
		var d: float = r[2]
		var k := "other" if d < 0.0 else ("<2cm" if d < 0.02 else ("2-10cm" if d < 0.1 else ("10cm-1m" if d < 1.0 else ">1m")))
		buckets[k] += 1
	print("  mismatches seen %d %s %s" % [_mm_rows.size(), by_prop, buckets])
	for r in _mm_rows.slice(0, 25):
		print("    tick %d %-20s %.4f alive %s pred %s recv %s" % r)


## The remote-present sub-spans (r_pose, r_held, r_tag, r_anim) are laps; `--fine 0` leaves them off to measure without the clock reads.
func _measure() -> void:
	var fine_was := FcFrameProbe.fine
	FcFrameProbe.fine = _fine
	FcFrameProbe.set_interval(1.0e9)
	await _measure_frames()
	FcFrameProbe.set_interval(0.0)
	FcFrameProbe.fine = fine_was


func _measure_frames() -> void:
	var frames := PackedFloat32Array()
	var steps := PackedInt32Array()
	var calls := 0.0
	var objs := 0.0
	var start := Time.get_ticks_usec()
	var last := start
	var last_phys := Engine.get_physics_frames()
	var net: GSNetManager = _client.get("net")
	var lead_sum := 0.0
	var fclock := GSMenuFrameClock.new()
	fclock.start(get_tree())
	var prof: RefCounted = null
	if "--profile" in OS.get_cmdline_user_args():
		prof = FrameProfile.new()
		prof.start(get_tree(), fclock)
	var perf0: Dictionary = net.perf_counters() if net != null and net.has_method(&"perf_counters") else {}
	var next_line := start + 2000000
	var line_perf: Dictionary = perf0
	var line_mm: Dictionary = {}
	while (Time.get_ticks_usec() - start) / 1.0e6 < _seconds:
		await get_tree().process_frame
		if "--timeline" in OS.get_cmdline_user_args() and Time.get_ticks_usec() >= next_line and net != null:
			next_line += 2000000
			var line := _timeline_line(net, start, line_perf, line_mm)
			line_perf = line[0]
			line_mm = line[1]
		var wp = _client.get("player")
		if wp != null and wp.get("controller") != null and wp.controller.state.is_wall_running():
			_wall_frames += 1
		if net != null and "--mismatches" in OS.get_cmdline_user_args():
			_note_mismatch(net.predictor.describe().get("last_mismatch", {}))
		var now := Time.get_ticks_usec()
		frames.append((now - last) / 1000.0)
		last = now
		var pf := Engine.get_physics_frames()
		steps.append(pf - last_phys)
		last_phys = pf
		calls += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		objs += Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
		if net != null:
			lead_sum += float(net.clock.describe().get("lead", 0.0))
	var n := frames.size()
	var sorted := frames.duplicate()
	sorted.sort()
	var step_sum := 0
	var step_max := 0
	for s in steps:
		step_sum += s
		step_max = maxi(step_max, s)
	var elapsed := (Time.get_ticks_usec() - start) / 1.0e6
	if "--mismatches" in OS.get_cmdline_user_args():
		_print_mismatches()
	print("client_bench: delay %d ms each way, burn %.1f ms, %d bots, %.0f s" % [roundi(_delay), _burn_ms, _bots, elapsed])
	print("  fps %.1f | frame p50 %.1f p95 %.1f max %.1f ms" % [n / elapsed, sorted[n / 2], sorted[int(n * 0.95)], sorted[n - 1]])
	if _json:
		_print_perf(sorted, elapsed)
	if prof != null:
		prof.stop()
		for line in prof.lines():
			print("PROFILE" + line)
	var fs := fclock.summary(elapsed + 1.0)
	fclock.stop()
	print("  physics %.2f ms/frame (%.2f ms/step) | script %.2f | render %.2f | wait %.2f | steps %.2f/frame (max %d) | draw calls %.0f objects %.0f" % [
		fs["physics_ms"], float(fs["physics_ms"]) / maxf(0.01, float(fs["steps"])), fs["script_ms"], fs["render_ms"], fs["wait_ms"],
		float(step_sum) / n, step_max, calls / n, objs / n])
	_print_net(net, perf0, n, lead_sum)
	for key: StringName in FcFrameProbe._sections:
		var row: PackedInt64Array = FcFrameProbe._sections[key]
		if String(key).ends_with("_n"):
			print("  %-12s %.1f/frame max %d" % [key, float(row[0]) / n, row[2]])
		else:
			print("  %-12s %.3f ms/frame  max %.2f  x%.2f" % [key, float(row[0]) / n / 1000.0, row[2] / 1000.0, float(row[1]) / n])
	print("  " + FcFrameProbe.stages_line(n, net.interpolator if net != null else null))
	print("  physics3d active %d pairs %d | nodes %d" % [
		int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
		int(Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS)),
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))])
	_measure_rest()


## One `--timeline` row and the two readings it differs from next time: [counters, mismatches].
func _timeline_line(net: GSNetManager, start: int, line_perf: Dictionary, line_mm: Dictionary) -> Array:
	var pc: Dictionary = net.perf_counters()
	var mm: Dictionary = net.predictor.describe().get("mismatches", {})
	var diff := {}
	for k in mm:
		var dv := int(mm[k]) - int(line_mm.get(k, 0))
		if dv > 0:
			diff[k] = dv
	var p = _client.get("player")
	print("  t=%4.1f alive %s replays %d skipped %d ticks %d steps %d %s" % [(Time.get_ticks_usec() - start) / 1e6,
		p != null and p.is_alive(), int(pc[&"reconciles"]) - int(line_perf[&"reconciles"]) - (int(pc[&"skipped"]) - int(line_perf[&"skipped"])),
		int(pc[&"skipped"]) - int(line_perf[&"skipped"]), int(pc[&"replayed_ticks"]) - int(line_perf[&"replayed_ticks"]),
		int(pc[&"client_ticks"]) - int(line_perf[&"client_ticks"]), diff])
	print("      last ", net.predictor.describe().get("last_mismatch", {}), " | draws %d objects %d" % [
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))])
	return [pc, mm]


func _print_net(net: GSNetManager, perf0: Dictionary, n: int, lead_sum: float) -> void:
	if not perf0.is_empty():
		var p1: Dictionary = net.perf_counters()
		var d := func(k: StringName) -> float: return float(int(p1[k]) - int(perf0[k]))
		print("  net: snapshots %.1f/frame %.3f ms | reconciles %.0f (skipped %.0f) %.3f ms/frame | replayed %.2f ticks/frame | predict %.3f ms/frame" % [
			d.call(&"snapshots") / n, d.call(&"snapshot_usec") / n / 1000.0, d.call(&"reconciles"), d.call(&"skipped"),
			d.call(&"reconcile_usec") / n / 1000.0, d.call(&"replayed_ticks") / n, d.call(&"predict_usec") / n / 1000.0])
	if net != null and net.predictor != null:
		print("  predictor %s | predicted identities %d" % [net.predictor.describe(), net.registry.predicted().size()])
	var clock: Dictionary = net.clock.describe() if net != null else {}
	print("  input lead %.1f ticks avg | clock rtt %s ms, jitter %s, snaps %s, catch-ups %s" % [lead_sum / n,
		clock.get("rtt_ms"), clock.get("jitter_ms"), clock.get("snaps"), clock.get("catch_ups")])


func _measure_rest() -> void:
	if "--nodes" in OS.get_cmdline_user_args():
		var by := {}
		var stack: Array[Node] = [get_tree().root]
		while not stack.is_empty():
			var nd: Node = stack.pop_back()
			stack.append_array(nd.get_children())
			if not (nd.is_physics_processing() or nd.is_processing()):
				continue
			var key := str(nd.get_script().resource_path) if nd.get_script() != null else nd.get_class()
			var e: Array = by.get(key, [0, 0, 0])
			e[0] += 1
			e[1] += int(nd.is_physics_processing())
			e[2] += int(nd.is_processing())
			by[key] = e
		for k: String in by:
			print("    %-70s n=%d phys=%d proc=%d" % [k, by[k][0], by[k][1], by[k][2]])

	if OS.get_cmdline_user_args().has("--render"):
		_print_render()


## `--render`: what the frame asks the GPU for, which a machine without one cannot time but
## can count: the viewport's anti-aliasing and scale, every light and whether it casts
## shadows, the environment's post effects, and the meshes, particles and materials drawn.
func _print_render() -> void:
	var vp := get_viewport()
	print("  viewport msaa %d fxaa %d scale %.2f mode %d" % [vp.msaa_3d, vp.screen_space_aa, vp.scaling_3d_scale, vp.scaling_3d_mode])
	var meshes := 0
	var cast := 0
	var particles := 0
	var mats := {}
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		if nd is Light3D:
			var l := nd as Light3D
			print("    light %-18s %-40s shadow %s visible %s" % [l.get_class(), str(l.get_path()).right(40), l.shadow_enabled, l.is_visible_in_tree()])
		elif nd is WorldEnvironment and (nd as WorldEnvironment).environment != null:
			var e := (nd as WorldEnvironment).environment
			print("    environment bg %d glow %s ssao %s ssr %s sdfgi %s fog %s vol %s tonemap %d" % [e.background_mode, e.glow_enabled, e.ssao_enabled, e.ssr_enabled, e.sdfgi_enabled, e.fog_enabled, e.volumetric_fog_enabled, e.tonemap_mode])
		elif nd is GPUParticles3D or nd is CPUParticles3D:
			particles += int((nd as Node3D).is_visible_in_tree())
		elif nd is MeshInstance3D and (nd as Node3D).is_visible_in_tree():
			var mi := nd as MeshInstance3D
			meshes += 1
			cast += int(mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
			if mi.mesh != null:
				for i in mi.mesh.get_surface_count():
					var m := mi.get_active_material(i)
					if m != null:
						mats[m.get_rid()] = true
	print("    visible meshes %d (shadow casters %d) | particles %d | distinct materials %d" % [meshes, cast, particles, mats.size()])
	# Every visible geometry instance by class and by the nearest scripted ancestor: what the
	# renderer's object count is made of (it counts each again per shadow split).
	var by := {}
	stack = [get_tree().root]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		if not (nd is VisualInstance3D) or not (nd as Node3D).is_visible_in_tree():
			continue
		var owner_node: Node = nd.get_parent()
		while owner_node != null and owner_node.get_script() == null:
			owner_node = owner_node.get_parent()
		var key := "%s in %s" % [nd.get_class(), (owner_node.get_script() as Script).resource_path.get_file() if owner_node != null else "-"]
		by[key] = int(by.get(key, 0)) + 1
	for k: String in by:
		if int(by[k]) >= 3:
			print("      %4d  %s" % [by[k], k])


## One machine-readable line: frame percentiles of the measured window, the worst frame
## either side of the cover dropping, seconds until the loading cover drops, peak resident memory, GPU name.
func _collect_textures(n: Node, seen: Dictionary) -> void:
	var mats: Array = []
	if n is GeometryInstance3D:
		mats.append((n as GeometryInstance3D).material_override)
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			for si in (n as MeshInstance3D).mesh.get_surface_count():
				mats.append((n as MeshInstance3D).get_active_material(si))
	for m: Variant in mats:
		if m is BaseMaterial3D:
			for slot in BaseMaterial3D.TEXTURE_MAX:
				var t := (m as BaseMaterial3D).get_texture(slot)
				if t != null:
					seen[t.get_instance_id()] = t
		elif m is ShaderMaterial:
			for u in (m as ShaderMaterial).shader.get_shader_uniform_list() if (m as ShaderMaterial).shader != null else []:
				var v: Variant = (m as ShaderMaterial).get_shader_parameter(u.name)
				if v is Texture2D:
					seen[(v as Texture2D).get_instance_id()] = v
	if n is TextureRect and (n as TextureRect).texture != null:
		seen[(n as TextureRect).texture.get_instance_id()] = (n as TextureRect).texture
	if n is Sprite3D and (n as Sprite3D).texture != null:
		seen[(n as Sprite3D).texture.get_instance_id()] = (n as Sprite3D).texture
	for c in n.get_children():
		_collect_textures(c, seen)


func _print_perf(sorted: PackedFloat32Array, elapsed: float) -> void:
	var n := sorted.size()
	var rss_kb := 0
	# Where the resident memory sits (MB): anonymous heap vs file-backed (pck, libs) from /proc, and the engine's own counters.
	var mem := {}
	var status := FileAccess.open("/proc/self/status", FileAccess.READ)
	while status != null and not status.eof_reached():
		var line := status.get_line()
		var key := line.get_slice(":", 0)
		if key in ["VmHWM", "VmRSS", "RssAnon", "RssFile", "RssShmem"]:
			var kb := int(line.get_slice(":", 1).strip_edges().get_slice(" ", 0))
			mem[key] = kb / 1024.0
			if key == "VmHWM":
				rss_kb = kb
	mem["static_mb"] = Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	mem["texture_mb"] = Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	mem["buffer_mb"] = Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0
	mem["video_mb"] = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	# Textures reachable from the live tree (materials and canvas items), biggest by pixels, to see what the texture memory is made of.
	var seen := {}
	_collect_textures(get_tree().root, seen)
	var rows: Array = []
	var by_dir := {}
	for t: Texture2D in seen.values():
		var px := t.get_width() * t.get_height()
		var path := t.resource_path
		rows.append([px, "%s %dx%d %s" % [path if path != "" else str(t.get_class()), t.get_width(), t.get_height(), t.get_class()]])
		var dir := path.get_base_dir().get_slice("/", 2) + "/" + path.get_base_dir().get_slice("/", 3)
		by_dir[dir] = float(by_dir.get(dir, 0.0)) + px * 4.0 / 1048576.0
	rows.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])
	var top: Array = []
	for k in mini(15, rows.size()):
		top.append(rows[k][1])
	mem["textures"] = rows.size()
	mem["top_textures"] = top
	mem["tex_rgba8_mb_by_dir"] = by_dir
	mem["objects"] = Performance.get_monitor(Performance.OBJECT_COUNT)
	mem["resources"] = Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	mem["nodes"] = Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var after_open: Dictionary = _rec.summary(2.0) if _rec != null else {}
	var vp := get_viewport().get_visible_rect().size
	var d := {
		"map": _map, "bots": _bots, "seconds": elapsed, "frames": n,
		"p50_ms": sorted[n / 2], "p95_ms": sorted[int(n * 0.95)], "p99_ms": sorted[int(n * 0.99)],
		"stall_ms": maxf(sorted[n - 1], float(after_open.get("window_worst_ms", 0.0))),
		"load_s": _gate_open_s, "rss_mb": rss_kb / 1024.0, "mem": mem,
		"gpu": RenderingServer.get_video_adapter_name(), "driver": RenderingServer.get_current_rendering_driver_name(),
		"resolution": "%dx%d" % [vp.x, vp.y], "godot": Engine.get_version_info().get("string", ""),
	}
	if _rec != null:
		d["worst_frames"] = Array(_rec.worst(5))
		d["worst_play"] = Array(_rec.worst(5, maxi(_rec.open_at, 0)))
	print("PERF " + JSON.stringify(d))


func _fail(why: String) -> void:
	printerr("client_bench: ", why)
	_finish(1)


func _finish(code: int) -> void:
	if _relay != null:
		_relay.stop()
	if _server_pid > 0:
		var _k := OS.kill(_server_pid)
	get_tree().quit(code)

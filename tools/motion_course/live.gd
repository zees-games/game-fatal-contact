extends Node

## The motion course in a live match: a dedicated server (this scene with `--role server`) drives bots through course.gd,
## and the shipped client, connected over UDP (through a lossy relay when asked), films them from the front, the side and
## behind while its own player runs the same commands for the first-person view. The bone numbers come from the CLIENT's
## drawn figures (recorder.gd). Run it through tools/motion_course/live.sh, which also makes the clips.
##   -- --out <abs dir> [--lag ms] [--jitter ms] [--loss 0..1] [--views front,side,follow,first] [--size 640x360]
##      [--bots 2] [--segments a,b] [--port n] [--limit s] [--weapons[=a,b]] [--offscreen 1]
## With --offscreen 1 the client is drawn in its own viewport by forced draws, so a minimized window still films
## (winpack/, the Windows station package).
## With --weapons the plan is weapons.gd's: the server refills and draws each weapon, the client switches with its slot keys,
## its own player is sampled with anim_review.gd's _sample() (weapons.json) and the server times it (timing.json).
## Out: motion.json, meta.json and _frames/<segment>_<view>/ with a ffmpeg concat list per clip.

const FcGame := preload("../../game/fc_game.gd")
const FcMap := preload("../../maps/fc_map.gd")
const FcModule := preload("../../game/fc_module.gd")
const FcBindings := preload("../../game/fc_bindings.gd")
const FcPresentation := preload("../../game/fc_presentation.gd")
const PlayerBody := preload("../../game/fc_player_body.gd")
const LoopbackServer := preload("../loopback_server.gd")
const Relay := preload("res://addons/gs_net/testing/gs_net_udp_relay.gd")
const Course := preload("course.gd")
const Recorder := preload("recorder.gd")
const Shot := preload("shot.gd")

const BOT_NAME := "Motion %d"
const LOOKER := "Looker"
const OUTSIDE: PackedStringArray = ["front", "side", "follow"]
## The input action the client presses for each of course.gd's.
const BOUND: Dictionary = {"jump": &"gs_fps_jump", "crouch": FcBindings.DUCK, "walk": FcBindings.WALK,
	"sprint": FcBindings.DASH, "fire": FcBindings.FIRE, "aim": FcBindings.AIM, "reload": FcBindings.RELOAD,
	"melee": FcBindings.BASH}
## Ticks between the client saying it is ready and the course's tick 0.
const LEAD_TICKS := 120

var _o := {"role": "client", "out": "", "lag": 0.0, "jitter": 0.0, "loss": 0.0, "views": "front,side,follow,first",
	"size": "640x360", "bots": 2, "segments": "", "port": 27311, "limit": 900.0, "offscreen": 0}

var _client: Node = null
var _link: GSClientLink = null
var _relay: RefCounted = null
var _recorder: RefCounted = Recorder.new()
var _views: PackedStringArray = []
var _cameras: Dictionary = {}
var _viewports: Dictionary = {}
## The client's own viewport with --offscreen 1 (a window that is never drawn); null with it in the root viewport.
var _screen: SubViewport = null
var _lists: Dictionary = {}
var _counts: Dictionary = {}
var _jobs: Array[int] = []
## Readbacks asked of the GPU and not yet answered, and the frames that had to stall it instead.
var _pending := 0
var _stalled := 0
var _start_tick := -1
var _tick_rate := 60
var _recording := false
var _shot_at := 0.0
var _held: PackedStringArray = []
var _marked: Dictionary = {}
var _last_feet: Dictionary = {}
var _wall_first := 0.0
var _began := 0
var _weapons := false
var _script: Script = Course
var _plan: Array = []
var _frames: Dictionary = {}
var _last_press := 0
var _acted := -1


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i in range(args.size() - 1):
		var key := args[i].trim_prefix("--")
		if args[i].begins_with("--") and _o.has(key):
			_o[key] = type_convert(args[i + 1], typeof(_o[key]))
	for arg in args:
		if arg.begins_with("--weapons"):
			_weapons = true
	GSLog.set_level(GSLog.Level.WARN)
	var _scratch := FcPresentation.use_scratch_settings("motion_course_" + str(_o.role))
	if str(_o.out) == "":
		_fail("no --out directory")
		return
	get_tree().create_timer(float(_o.limit), true, false, true).timeout.connect(func() -> void: _fail("over --limit"))
	if _weapons:
		_script = load("res://tools/motion_course/weapons.gd")
		for s: Dictionary in _script.call("segments"):
			_plan.append(s.merged({"spot": &"flat"}))
	else:
		_plan = Course.segments()
	if _o.role == "server":
		_serve.call_deferred()
	else:
		_run.call_deferred()


func _fail(why: String) -> void:
	printerr("motion_course %s: FAIL %s" % [_o.role, why])
	if _relay != null:
		_relay.stop()
	get_tree().quit(1)


func _path(name: String) -> String:
	return str(_o.out).path_join(name)


func _note(name: String, body: Dictionary) -> void:
	var file := FileAccess.open(_path(name + ".tmp"), FileAccess.WRITE)
	file.store_string(JSON.stringify(body))
	file.close()
	var _err := DirAccess.rename_absolute(_path(name + ".tmp"), _path(name))


func _until(done: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not done.call():
		if Time.get_ticks_msec() > end:
			return false
		await get_tree().process_frame
	return true


# --- the plan -----------------------------------------------------------------------------------------------------

## The segment at or next after [param tick], {} past the end.
func _segment_at(tick: int) -> Dictionary:
	for s: Dictionary in _plan:
		if tick < int(s.start) + int(s.ticks):
			return s
	return {}


func _length() -> int:
	return int(_plan[-1].start) + int(_plan[-1].ticks) if not _plan.is_empty() else 0


func _command_at(bot: int, tick: int) -> Dictionary:
	return _script.call("command", bot, tick)


func _only(name: String) -> bool:
	return str(_o.segments) == "" or str(_o.segments).split(",").has(name)


# --- server -------------------------------------------------------------------------------------------------------

func _serve() -> void:
	var game := FcGame.new()
	game.name = "Arena"
	game.tick_rate = 60
	game.score_limit = 0
	game.time_limit_sec = 0.0
	game.warmup_sec = 0.0
	game.headless = true
	game.register_service = true
	add_child(game)
	var map: FcMap = FcMap.by_id(Course.MAP)
	var _set := game.setup(map if map != null else FcMap.dm_box())
	var data := "user://motion_course_server"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(data))
	var server := await LoopbackServer.boot(self, LoopbackServer.config("motion course", int(_o.port), data, "warn"), "motion_course server")
	if server == null:
		_fail("no server")
		return
	var module := server.modules.get_module("arena") as FcModule
	var quota: GSBotQuota = module.get("_bot_quota")
	# "fixed" at our own count, or the quota removes the bots added here (driver.gd).
	quota.mode_cvar.force_set("fixed")
	quota.quota_cvar.force_set(str(_o.bots))
	quota.empty_cvar.force_set("1")
	var g: FcGame = module.game
	g.start(0)
	_endless(g)
	for i in int(_o.bots):
		var id: int = module.bridge.add_bot(BOT_NAME % (i + 1))
		if id == 0:
			_fail("bot %d refused" % i)
			return
	_note("server_ready.json", {"port": int(_o.port)})
	if not await _until(func() -> bool: return FileAccess.file_exists(_path("client_ready.json")), float(_o.limit)):
		_fail("no client")
		return
	var looker := 0
	for id: int in g.player_ids():
		var player: Node = g.player_for(id)
		if player != null and str(player.get(&"display_name")) == LOOKER:
			looker = id
			player.health.invulnerable = true
			g.end_spawn_protection(id)
	var driver := _install_driver(module)
	if driver == null:
		_fail("no driver")
		return
	var timing := {}
	if _weapons:
		driver.set("plan", _plan)
		driver.set("source", Callable(_script, "command"))
		driver.set("weapon", &"")
		var ids: Array[int] = module.bridge.bot_ids()
		for who: Array in [["looker", looker], ["bot", ids[0]]]:
			var player: Node = g.player_for(who[1]) if who[1] != 0 else null
			if player != null:
				player.used.connect(func(outcome: GSWeaponOutcome) -> void: _used(timing, who[0], driver, outcome))
	driver.call(&"start")
	if not await _until(func() -> bool: return int(driver.get("_start")) >= 0, 60.0):
		_fail("the driver never ticked")
		return
	var start_tick := int(driver.get("_start"))
	_note("start.json", {"tick": start_tick, "rate": int(g.tick_rate)})
	print("motion_course server: course at tick %d, %d bots, looker %d" % [start_tick, int(_o.bots), looker])
	var placed := {}
	var refilled := {}
	var end := Time.get_ticks_msec() + int(float(_o.limit) * 1000.0)
	while not FileAccess.file_exists(_path("client_done.json")) and Time.get_ticks_msec() < end:
		if looker != 0:
			_place_looker(g, driver, looker, maxi(int(driver.call(&"course_tick")), 0), placed)
		if _weapons:
			var tick := int(driver.call(&"course_tick"))
			_refill(g, module.bridge.bot_ids(), looker, tick, refilled)
			_time(timing, g, {"looker": looker, "bot": module.bridge.bot_ids()[0]}, tick)
		await get_tree().physics_frame
	if _weapons:
		_note_timing(timing)
	get_tree().quit(0)


## The export's 0 means "the mode's number", so the live match keeps the mode's clock: it ran out part way through a long
## course, and the intermission froze the bots (weapons clips filmed with the wrong gun) and then respawned them.
func _endless(game: FcGame) -> void:
	game.match_node.rules.time_limit_sec = 0.0
	game.match_node.rules.score_limit = 0


func _note_timing(timing: Dictionary) -> void:
	var summary := _summarise(timing)
	Shot.warn_held(summary)
	_note("timing.json", summary)


## Full ammo for the segment's weapon (and the partner a draw or switch starts from) as each segment starts.
func _refill(game: FcGame, bots: Array, looker: int, tick: int, refilled: Dictionary) -> void:
	var s := _segment_at(tick) if tick >= 0 else {}
	if s.is_empty() or tick < int(s.start):
		return
	var everyone: Array = bots.duplicate()
	if looker != 0:
		everyone.append(looker)
	for id: int in everyone:
		var key := "%d/%d" % [id, int(s.start)]
		var player: Node = game.player_for(id)
		if refilled.has(key) or player == null or not player.health.alive:
			continue
		var def: GSWeaponDef = player.arsenal.catalogue.get_def(StringName(s.weapon))
		# Giving into the slot in hand swaps the gun in place: a draw waits until the partner is out, so it is a real draw.
		if s.action == "draw" and player.arsenal.current_slot() == def.slot and tick - int(s.start) < 45:
			continue
		refilled[key] = true
		var held: GSWeaponSlot = player.arsenal.slot_at(def.slot)
		if held == null or held.id() != def.id:
			var given: GSResult = player.arsenal.give(def.id)
			if not given.ok:
				push_warning("motion_course: %s" % given.error)
		else:
			held.magazine = def.magazine
			var _added: Variant = player.arsenal.add_ammo(def.ammo_type, def.reserve)
		if s.action in ["draw", "switch"]:
			var partner: StringName = _command_at(0, int(s.start) + (0 if s.action == "draw" else 31)).weapon
			var other: GSWeaponDef = player.arsenal.catalogue.get_def(partner)
			var there: GSWeaponSlot = player.arsenal.slot_at(other.slot) if other != null else null
			if other != null and (there == null or there.id() != partner):
				var _given: GSResult = player.arsenal.give(partner)


func _timing_row(timing: Dictionary, who: String, segment: String) -> Dictionary:
	return (timing.get_or_add(segment, {}) as Dictionary).get_or_add(who,
			{"uses": [], "reload_ticks": 0, "reloads": 0, "was_reloading": false, "end_held": "", "end_magazine": -1})


func _used(timing: Dictionary, who: String, driver: Node, outcome: GSWeaponOutcome) -> void:
	var tick := int(driver.call(&"course_tick"))
	var s := _segment_at(tick) if tick >= 0 else {}
	if s.is_empty() or tick < int(s.start):
		return
	var bash := outcome.events.any(func(e: Dictionary) -> bool: return str(e.get("event", "")) == "bash")
	(_timing_row(timing, who, str(s.name)).uses as Array).append([tick - int(s.start), "bash" if bash else String(outcome.kind)])


## One server tick of what the arsenal is doing: the authoritative timing of the match.
func _time(timing: Dictionary, game: FcGame, people: Dictionary, tick: int) -> void:
	var s := _segment_at(tick) if tick >= 0 else {}
	if s.is_empty() or tick < int(s.start):
		return
	for who: String in people:
		var player: Node = game.player_for(people[who]) if people[who] != 0 else null
		if player == null:
			continue
		var row := _timing_row(timing, who, str(s.name))
		var reloading: bool = player.arsenal.is_reloading()
		if reloading:
			row.reload_ticks += 1
			if not row.was_reloading:
				row.reloads += 1
		row.was_reloading = reloading
		var slot: GSWeaponSlot = player.arsenal.current()
		row.end_held = String(slot.id()) if slot != null else ""
		row.end_magazine = slot.magazine if slot != null else -1


## What the script asked for beside what the server saw, per segment.
func _summarise(timing: Dictionary) -> Dictionary:
	var out := {}
	for s: Dictionary in _plan:
		var name := str(s.name)
		if not timing.has(name):
			continue
		var presses := {"fire": [], "melee": [], "reload": []}
		var before := PackedStringArray()
		var wanted := &""
		for t in int(s.ticks):
			var now := _command_at(0, int(s.start) + t)
			for action: String in presses:
				if (now.actions as PackedStringArray).has(action) and not before.has(action):
					(presses[action] as Array).append(t)
			before = now.actions
			wanted = now.weapon
		var def: GSWeaponDef = AwWeaponCatalogue.table()[StringName(s.weapon)]
		out[name] = {"ticks": int(s.ticks), "pressed_at": presses, "wanted_at_end": String(wanted),
			"planned_reload_ticks": _script.call("_reload_ticks", def), "magazine": def.magazine,
			"cadence_ticks": _script.call("_course_ticks", def, def.use_interval_ticks), "fire_mode": def.fire_mode}
		for who: String in timing[name]:
			var row: Dictionary = timing[name][who]
			var _was := row.erase("was_reloading")
			out[name][who] = row
	return out


## Lane A's driver: the bots stand on their spots and obey course.gd from now on.
func _install_driver(module: FcModule) -> Node:
	var script := load("res://tools/motion_course/driver.gd") as Script
	if script == null or not script.can_instantiate():
		return null
	return script.call(&"install", module.bridge, module.game)


## The client's own player goes to the place after the last bot, once in each segment's gap, holding the bots' weapon.
func _place_looker(game: FcGame, driver: Node, looker: int, tick: int, placed: Dictionary) -> void:
	var s := _segment_at(tick)
	if s.is_empty() or tick >= int(s.start) or placed.has(int(s.start)):
		return
	var player: Node = game.player_for(looker)
	if player == null or not player.health.alive:
		return
	placed[int(s.start)] = true
	var spot: Dictionary = Course.SPOTS[s.spot]
	player.controller.teleport((spot.at as Vector3) + (spot.step as Vector3) * int(_o.bots), rad_to_deg(float(spot.yaw)), 0.0)
	var slot: int = driver.call(&"_slot_of", player, driver.get(&"weapon"))
	if slot > 0:
		player.arsenal.equip(slot)


# --- client -------------------------------------------------------------------------------------------------------

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(_path("_frames"))
	_views = str(_o.views).split(",", false)
	if not await _until(func() -> bool: return FileAccess.file_exists(_path("server_ready.json")), 300.0):
		_fail("the server never came up")
		return
	var port := int(_o.port)
	if float(_o.lag) > 0.0 or float(_o.jitter) > 0.0 or float(_o.loss) > 0.0:
		_relay = Relay.new()
		_relay.seed = 20261226
		_relay.up.configure(float(_o.loss), float(_o.lag), float(_o.jitter))
		_relay.down.configure(float(_o.loss), float(_o.lag), float(_o.jitter))
		var relayed: GSResult = _relay.start(0, "127.0.0.1", port)
		if not relayed.ok:
			_fail("relay: %s" % relayed.error)
			return
		port = _relay.port()
	_link = GSClientLink.new()
	_link.name = "Server"
	_link.player_name = LOOKER
	_link.transport_preference = "udp"
	_link.udp_address = "127.0.0.1:%d" % port
	add_child(_link)
	_link.connect_to_server(_link.udp_address)
	if not await _until(func() -> bool: return _link.is_playing(), 60.0):
		_fail("never connected")
		return
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("mouse_capture_override", true)
	if int(_o.offscreen) != 0:
		_open_screen()
		_screen.add_child(_client)
	else:
		add_child(_client)
	var ready := await _until(func() -> bool:
		var me: Node = _client.get("player")
		var net: Object = _client.get("net")
		var gate: Object = _client.get("gate")
		if me == null or not me.is_alive() or net == null or not net.clock.is_synced() or (gate != null and not gate.is_open()):
			return false
		for i in int(_o.bots):
			var bot := _bot(i)
			if bot == null or bot.figure == null or bot.figure.skeleton() == null:
				return false
		return true, 600.0)
	if not ready:
		_fail("the client never saw itself and the bots")
		return
	_make_cameras()
	if _weapons:
		if not get_tree().has_method(&"_sample"):
			_fail("--weapons needs the client run as -s tools/motion_course/live_lab.gd")
			return
		get_tree().set(&"client", _client)
	# Settle: the figures' art and the cameras' first frames.
	await _settle()
	_note("client_ready.json", {})
	if not await _until(func() -> bool: return FileAccess.file_exists(_path("start.json")), 60.0):
		_fail("the course never started")
		return
	var start: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_path("start.json")))
	_start_tick = int(start.tick)
	_tick_rate = int(start.rate)
	process_priority = -100
	_recording = true
	RenderingServer.frame_pre_draw.connect(_on_pre_draw)
	RenderingServer.frame_post_draw.connect(_on_post_draw)
	var wall := Time.get_ticks_msec()
	var done := await _until(func() -> bool: return _course_tick(true) >= _length(), float(_o.limit))
	_recording = false
	_release()
	await _until(func() -> bool: return _pending == 0, 10.0)
	for job in _jobs:
		WorkerThreadPool.wait_for_task_completion(job)
	if not done:
		_fail("the course did not finish (tick %.0f of %d)" % [_course_tick(true), _length()])
		return
	_finish((Time.get_ticks_msec() - wall) / 1000.0)


## The course tick the client's own player acts on (its input tick), or ([param drawn]) the one the drawn bots show.
func _course_tick(drawn: bool) -> float:
	var net: Object = _client.get("net")
	var server_tick := float(net.clock.tick)
	if drawn:
		server_tick = _client.get("bridge").drawn_tick(net.clock.render_alpha())
		if server_tick < 0.0:
			return -1.0
	return (server_tick - _start_tick) * Course.TICK_RATE / _tick_rate


func _bot(i: int) -> Node3D:
	var game: Object = _client.get("game")
	var wanted := BOT_NAME % (i + 1)
	for player: Node3D in game.players():
		if str(player.get(&"display_name")) == wanted:
			return player
	return null


func _size() -> Vector2i:
	var parts := str(_o.size).split("x")
	return Vector2i(int(parts[0]), int(parts[1]))


## A minimized window is never drawn, so the client gets a viewport of its own and every frame is forced
## (_process). The outside views share its world.
func _open_screen() -> void:
	_screen = SubViewport.new()
	_screen.size = _size()
	_screen.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_screen.msaa_3d = get_viewport().msaa_3d
	# The game reads its viewport's world_3d, which a SubViewport only has when it is given one.
	_screen.world_3d = get_viewport().find_world_3d()
	add_child(_screen)
	RenderingServer.render_loop_enabled = false


func _make_cameras() -> void:
	var size := _size()
	var main: Viewport = _screen if _screen != null else get_viewport()
	var me: Node = _client.get("player")
	var mask := 0xFFFFF & ~(1 << (PlayerBody.OWN_SHADOW_LAYER - 1)) & ~(1 << (Shot.LOOKER_LAYER - 1))
	var model: Object = me.weapons.view_model() if me.get(&"weapons") != null else null
	var layer: int = int(model.get(&"view_layer")) if model != null and model.get(&"view_layer") != null else 20
	if layer > 0:
		mask &= ~(1 << (layer - 1))
	for view in OUTSIDE:
		if not _views.has(view):
			continue
		var port := SubViewport.new()
		port.size = size
		port.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		port.msaa_3d = main.msaa_3d
		add_child(port)
		var camera := Camera3D.new()
		camera.cull_mask = mask
		camera.fov = 50.0
		port.add_child(camera)
		camera.current = true
		_viewports[view] = port
		_cameras[view] = camera
	if _views.has("first"):
		_viewports["first"] = main
	# The figures pose fully only for cameras that count (real_match.gd).
	var watchers: Variant = (GSHumanoidFrames as Script).get(&"watchers")
	if watchers is Array:
		for camera: Camera3D in _cameras.values():
			(watchers as Array).append(camera)


## Waits for the figures' art and the cameras' first frames. Offscreen (a station job, whose user folder is new) also
## until shaders and pipelines stop compiling, or the course is filmed at a few frames a second.
func _settle() -> void:
	await get_tree().create_timer(3.0).timeout
	var end := Time.get_ticks_msec() + 240000
	var seen := -1
	while _screen != null and Time.get_ticks_msec() < end:
		var from := Engine.get_process_frames()
		var at := Time.get_ticks_msec()
		await get_tree().create_timer(5.0, true, false, true).timeout
		var fps := (Engine.get_process_frames() - from) * 1000.0 / maxf(1.0, Time.get_ticks_msec() - at)
		var compiled := 0
		for monitor in [Performance.PIPELINE_COMPILATIONS_MESH, Performance.PIPELINE_COMPILATIONS_SURFACE,
				Performance.PIPELINE_COMPILATIONS_DRAW, Performance.PIPELINE_COMPILATIONS_SPECIALIZATION]:
			compiled += int(Performance.get_monitor(monitor))
		print("motion_course client: warming, %.1f fps, %d pipelines" % [fps, compiled])
		if fps >= 30.0 and compiled == seen:
			return
		seen = compiled


## Before anything else in the frame: the client's own player is told what the course says, as a person's keys would.
func _process(delta: float) -> void:
	if _screen != null:
		# Deferred: drawn once every node has had its frame, as the engine's own draw is.
		RenderingServer.force_draw.call_deferred(true, delta)
	if not _recording:
		return
	var tick := int(floor(_course_tick(false)))
	var segment := _segment_at(tick) if tick >= 0 else {}
	if segment.is_empty():
		_release()
		return
	var command := _command_at(int(_o.bots), tick)
	if _weapons:
		_switch(command.weapon)
	# A tap shorter than one drawn frame is still pressed, for this frame: the bots get every tick, so must we.
	var actions := PackedStringArray(command.actions)
	for at in range(maxi(_acted + 1, int(segment.start)), tick):
		for action: String in _command_at(int(_o.bots), at).actions:
			if not actions.has(action):
				actions.append(action)
	_acted = tick
	var held := PackedStringArray()
	var move: Vector2 = command.move
	if move.y > 0.0: held.append("gs_fps_forward")
	if move.y < 0.0: held.append("gs_fps_back")
	if move.x > 0.0: held.append("gs_fps_right")
	if move.x < 0.0: held.append("gs_fps_left")
	for action: String in actions:
		var bound: StringName = BOUND.get(action, &"")
		if bound != &"":
			held.append(String(bound))
	for action in _held:
		if not held.has(action):
			Input.action_release(action)
	for action in held:
		if not _held.has(action):
			Input.action_press(action)
	_held = held
	var spot: Dictionary = Course.SPOTS[segment.spot]
	var sampler: Object = _client.get("_sampler")
	sampler.look_at_angles(rad_to_deg(float(spot.yaw) + float(command.yaw)), rad_to_deg(float(command.pitch)))


## Draws [param id] as a player would, with its slot key, once it is carried and not already in hand.
func _switch(id: StringName) -> void:
	var me: Node = _client.get("player")
	if id == &"" or me == null or Time.get_ticks_msec() - _last_press < 250:
		return
	var def: GSWeaponDef = me.arsenal.catalogue.get_def(id)
	var held: GSWeaponSlot = me.arsenal.slot_at(def.slot) if def != null else null
	if held == null or held.id() != id or me.arsenal.current_slot() == def.slot:
		return
	# The game reads slot presses only from keys and mouse buttons, so the bound one is sent, not the action.
	for bound: InputEvent in InputMap.action_get_events(FcBindings.SLOTS[def.slot - 1]):
		if not bound is InputEventKey:
			continue
		_last_press = Time.get_ticks_msec()
		for pressed: bool in [true, false]:
			# A fresh event: parse_input_event keeps the one it is given until the next flush.
			var event := InputEventKey.new()
			var key := bound as InputEventKey
			event.keycode = key.keycode
			event.physical_keycode = key.physical_keycode
			event.shift_pressed = key.shift_pressed
			event.ctrl_pressed = key.ctrl_pressed
			event.alt_pressed = key.alt_pressed
			event.pressed = pressed
			Input.parse_input_event(event)
			if _screen != null:
				_screen.push_input(event)
		return


func _release() -> void:
	for action in _held:
		Input.action_release(action)
	_held = PackedStringArray()


## The segment the drawn bots are in, or {} in a gap, past the end or not asked for.
func _drawn_segment() -> Dictionary:
	var tick := _course_tick(true)
	if tick < 0.0:
		return {}
	var segment := _segment_at(int(tick))
	if segment.is_empty() or tick < float(segment.start):
		return {}
	if not _only(str(segment.name)):
		return {}
	return segment


## The cameras follow bot 1 on the segment's own heading, so a turn is seen as a turn.
func _on_pre_draw() -> void:
	if not _recording or _cameras.is_empty():
		return
	var segment := _segment_at(maxi(0, int(_course_tick(true))))
	var bot := _bot(0)
	if segment.is_empty() or bot == null or bot.figure == null:
		return
	Shot.hide_looker(_client)
	var spot: Dictionary = Course.SPOTS[segment.spot]
	var into := _course_tick(true) - float(segment.start)
	Shot.place(_client, _cameras, bot.figure.global_position, spot, str(segment.name), into)


func _on_post_draw() -> void:
	if not _recording:
		return
	if _weapons:
		_sample_own()
	var segment := _drawn_segment()
	if segment.is_empty():
		return
	var name := str(segment.name)
	var tick := _course_tick(true)
	var t := (tick - float(segment.start)) / Course.TICK_RATE
	var wall := Time.get_ticks_usec() / 1.0e6
	for i in int(_o.bots):
		var bot := _bot(i)
		if bot == null or bot.figure == null:
			continue
		var clip := name if i == 0 else "%s@%d" % [name, i + 1]
		var skeleton: Skeleton3D = bot.figure.skeleton()
		if skeleton == null:
			continue
		var feet: Vector3 = bot.figure.global_position
		var last: Array = _last_feet.get(clip, [feet, t])
		var moved := Vector2(feet.x - last[0].x, feet.z - last[0].z).length()
		var speed: float = moved / (t - float(last[1])) if t > float(last[1]) else 0.0
		_last_feet[clip] = [feet, t]
		var state: Object = bot.controller.state
		_recorder.begin(clip, skeleton)
		_mark(clip, int(segment.start), int(tick))
		_recorder.sample(t, Transform3D(Basis(Vector3.UP, deg_to_rad(float(state.yaw))), feet), speed, not state.is_grounded())
	# Offscreen keeps 80 frames a second at most: a fast GPU would write more than one job output may hold.
	if _screen != null and wall - _shot_at < 0.0125:
		return
	_shot_at = wall
	for view: String in _viewports:
		_shot(name, view, wall)


## The client's own weapon and arms this frame, on the tick its input is on (not the drawn bots').
func _sample_own() -> void:
	var tick := _course_tick(false)
	var s := _segment_at(int(tick)) if tick >= 0.0 else {}
	if s.is_empty() or tick < float(s.start) or not _only(str(s.name)):
		return
	var frame: Dictionary = get_tree().call(&"_sample", (tick - float(s.start)) / Course.TICK_RATE)
	(_frames.get_or_add(str(s.name), []) as Array).append(frame)


func _judge() -> void:
	var total := 0
	var seconds := 0.0
	var clips := {}
	for name: String in _frames:
		var frames: Array = _frames[name]
		total += frames.size() - 1
		seconds += float(frames[-1].t) - float(frames[0].t)
		clips[name] = {"frames": frames}
	var fps := maxi(1, roundi(total / seconds)) if seconds > 0.0 else 60
	var run: Dictionary = _script.call("judge_run", {"fps": fps, "clips": clips}, get_tree().get(&"_model_facts"))
	var file := FileAccess.open(_path("weapons.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(run))
	file.close()
	print("motion_course client: weapons %d clips judged at %d fps" % [clips.size(), fps])


## Marks the inputs the course gave since this clip's last frame.
func _mark(clip: String, start: int, tick: int) -> void:
	var from: int = _marked.get(clip, start - 1)
	for at in range(from + 1, tick + 1):
		var now := _command_at(0, at)
		var was := _command_at(0, at - 1) if at > start else {"move": Vector2.ZERO, "yaw": now.yaw, "actions": PackedStringArray()}
		if now.get("event", &"") != &"":
			_recorder.event(String(now.event))
		for action: String in now.actions:
			if not (was.actions as PackedStringArray).has(action):
				_recorder.event(action)
		if (was.move as Vector2) == Vector2.ZERO and (now.move as Vector2) != Vector2.ZERO:
			_recorder.event("move")
		elif (was.move as Vector2) != Vector2.ZERO and (now.move as Vector2) == Vector2.ZERO:
			_recorder.event("stop")
		var turning: bool = not is_equal_approx(float(now.yaw), float(was.yaw))
		var turned := at - 2 >= start and not is_equal_approx(float(was.yaw), float(_command_at(0, at - 2).yaw))
		if turning and not turned:
			_recorder.event("turn")
	_marked[clip] = maxi(from, tick)


func _shot(segment: String, view: String, wall: float) -> void:
	# "rifle/idle" must not nest a directory: live.sh takes one level under _frames.
	var key := "%s_%s" % [segment.replace("/", "-"), view]
	var dir := _path("_frames/" + key)
	if not _lists.has(key):
		DirAccess.make_dir_recursive_absolute(dir)
		_lists[key] = []
		_counts[key] = 0
	var file := "%05d.jpg" % _counts[key]
	_counts[key] += 1
	(_lists[key] as Array).append([file, wall])
	_grab(_viewports[view] as Viewport, dir.path_join(file))


## get_image stalls the pipeline once per view, which held four views under 50 fps on a GTX 1660 Ti.
## The asynchronous readback answers a few frames later with the same pixels.
func _grab(port: Viewport, path: String) -> void:
	var device := RenderingServer.get_rendering_device()
	if device != null:
		var texture := RenderingServer.texture_get_rd_texture(port.get_texture().get_rid())
		if texture.is_valid():
			var format := device.texture_get_format(texture)
			if format.format == RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM:
				_pending += 1
				if device.texture_get_data_async(texture, 0, _on_read.bind(path, format.width, format.height)) == OK:
					return
				_pending -= 1
	_stalled += 1
	_save(port.get_texture().get_image(), path)


func _on_read(data: PackedByteArray, path: String, width: int, height: int) -> void:
	_pending -= 1
	_save(Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, data), path)


func _save(image: Image, path: String) -> void:
	if image == null:
		return
	# A finished task holds its image until it is waited for: unreaped, a full run keeps ~10 GB and is OOM-killed.
	while not _jobs.is_empty() and WorkerThreadPool.is_task_completed(_jobs[0]):
		WorkerThreadPool.wait_for_task_completion(_jobs.pop_front())
	_jobs.append(WorkerThreadPool.add_task(func() -> void: var _e := image.save_jpg(path, 0.9)))


func _finish(seconds: float) -> void:
	# Each frame holds until the next was drawn, so a clip plays at the speed it happened whatever the frame rate.
	var rates := {}
	for key: String in _lists:
		var rows: Array = _lists[key]
		var list := FileAccess.open(_path("_frames/%s/frames.txt" % key), FileAccess.WRITE)
		for i in rows.size():
			var hold: float = float(rows[i + 1][1]) - float(rows[i][1]) if i + 1 < rows.size() else 1.0 / 60.0
			list.store_line("file '%s'" % rows[i][0])
			list.store_line("duration %.6f" % clampf(hold, 0.001, 1.0))
		var span: float = float(rows[-1][1]) - float(rows[0][1])
		rates[key] = snappedf((rows.size() - 1) / span, 0.1) if span > 0.0 else 0.0
	if _weapons:
		_judge()
	var version: int = _script.get_script_constant_map()["VERSION"]
	var err: int = _recorder.write(_path("motion.json"), version)
	var meta := {
		"course_version": version, "plan": "weapons" if _weapons else "course", "map": String(Course.MAP), "date": Time.get_datetime_string_from_system(true),
		"commit": OS.get_environment("MOTION_COMMIT"), "engine": Engine.get_version_info().string,
		"renderer": RenderingServer.get_video_adapter_name(), "stalled_readbacks": _stalled, "peak_static_mb": OS.get_static_memory_peak_usage() / 1048576, "size": str(_o.size), "views": Array(_views), "bots": int(_o.bots),
		"segments_only": str(_o.segments), "lag_ms_each_way": float(_o.lag), "jitter_ms": float(_o.jitter), "loss_each_way": float(_o.loss),
		"relay": {"up": _relay.up.describe(), "down": _relay.down.describe()} if _relay != null else {},
		"wall_seconds": seconds, "course_seconds": float(_length()) / Course.TICK_RATE, "clip_fps": rates,
	}
	var file := FileAccess.open(_path("meta.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(meta, "\t"))
	file.close()
	_note("client_done.json", {})
	if _relay != null:
		_relay.stop()
	_link.disconnect_from_server("done")
	var ok := err == OK and not _lists.is_empty()
	print("motion_course client: %s clips=%d wall=%.0fs renderer=%s" % ["OK" if ok else "FAIL", _lists.size(), seconds, meta.renderer])
	get_tree().quit(0 if ok else 1)

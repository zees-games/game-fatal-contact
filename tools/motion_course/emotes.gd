extends "live.gd"

## Every emote on a player's avatar in a live match, as another player sees it and as the player does: a dedicated server,
## a performer client that asks for each emote as a person does, walks during it and fires during it, and an observer
## client that films the performer from the front and the side. Run it through live.sh --emotes[=id,id] (the roles are
## `server`, `performer` and `client`, the observer). --body fc_swat|fc_military draws every player in that team body.
## Out: _frames/<id>_<front|side|first>/.

const HumanoidClips := preload("res://addons/gs_player_char/core/gs_humanoid_clips.gd")
## No player can ask for this one (it is not in STARTER_KINDS): the observer plays it on the performer's drawn figure.
const ON_FIGURE := &"figure"
## Ids by request kind (GSGameAvatarLoadouts.STARTER_KINDS), filmed in this order. The first is asked for by its key.
const EMOTES := [["cheer", &"emote"], ["clap", &"emote"], ["bow", &"emote"], ["dance", &"emote"],
	["sit", &"pose"], ["salute", &"pose"], ["arms_crossed", &"pose"], ["hands_on_hips", &"pose"],
	["wave", &"gesture"], ["point", &"gesture"], ["thumbs_up", &"gesture"], ["nod", &"gesture"], ["shrug", &"gesture"],
	["shake_head", ON_FIGURE]]
const SEGMENT := 330
## Segment ticks: the emote, a walk during it, the emote again, a shot during it.
const ASK := 30
const WALK_FROM := 150
const WALK_TO := 200
const AGAIN := 230
const FIRE_AT := 280

## An ask is due: an event a few times a run, not work of every frame.
signal ask_due(segment: Dictionary, at: int)

var _asked := {}
var _input: Node = null


func _ready() -> void:
	_o["body"] = ""
	var args := OS.get_cmdline_user_args()
	for i in range(args.size() - 1):
		var key := args[i].trim_prefix("--")
		if args[i].begins_with("--") and _o.has(key):
			_o[key] = type_convert(args[i + 1], typeof(_o[key]))
	var only := PackedStringArray()
	for arg in args:
		if arg.begins_with("--emotes="):
			only = arg.trim_prefix("--emotes=").split(",", false)
	_o.bots = 1
	_o.views = "first" if _o.role == "performer" else "front,side"
	GSLog.set_level(GSLog.Level.WARN)
	ask_due.connect(_on_ask_due)
	var _scratch := FcPresentation.use_scratch_settings("motion_emotes_" + str(_o.role))
	var at := 0
	for row: Array in EMOTES:
		if only.is_empty() or only.has(row[0]):
			at += Course.GAP
			_plan.append({"name": row[0], "kind": row[1], "start": at, "ticks": SEGMENT, "spot": &"flat"})
			at += SEGMENT
	if str(_o.out) == "" or _plan.is_empty():
		_fail("no --out directory or no emote")
		return
	get_tree().create_timer(float(_o.limit), true, false, true).timeout.connect(func() -> void: _fail("over --limit"))
	if _o.role == "server":
		_serve.call_deferred()
	else:
		_run.call_deferred()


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
	var data := "user://motion_emotes_server"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(data))
	var server := await LoopbackServer.boot(self, LoopbackServer.config("motion emotes", int(_o.port), data, "warn"), "motion_emotes server")
	if server == null:
		_fail("no server")
		return
	var module := server.modules.get_module("arena") as FcModule
	var quota: GSBotQuota = module.get("_bot_quota")
	quota.mode_cvar.force_set("fixed")
	quota.quota_cvar.force_set("0")
	var g: FcGame = module.game
	g.start(0)
	_endless(g)
	_note("server_ready.json", {"port": int(_o.port)})
	if not await _until(func() -> bool: return FileAccess.file_exists(_path("client_ready.json")) \
			and FileAccess.file_exists(_path("performer_ready.json")), float(_o.limit)):
		_fail("the clients never came")
		return
	var spot: Dictionary = Course.SPOTS[&"flat"]
	var who := {}
	for id: int in g.player_ids():
		var player: Node = g.player_for(id)
		if player != null:
			who[str(player.get(&"display_name"))] = player
			player.health.invulnerable = true
			g.end_spawn_protection(id)
	if not who.has(LOOKER) or not who.has(BOT_NAME % 1):
		_fail("players %s" % [who.keys()])
		return
	var performer: Node = who[BOT_NAME % 1]
	var home: Vector3 = spot.at
	performer.controller.teleport(home, rad_to_deg(float(spot.yaw)), 0.0)
	who[LOOKER].controller.teleport(home + (spot.step as Vector3) * 5.0, rad_to_deg(float(spot.yaw)), 0.0)
	var net: Object = module.get("net")
	var start: int = net.clock.tick + int(g.tick_rate)
	_note("start.json", {"tick": start, "rate": int(g.tick_rate)})
	var placed := {}
	var end := Time.get_ticks_msec() + int(float(_o.limit) * 1000.0)
	while not (FileAccess.file_exists(_path("client_done.json")) and FileAccess.file_exists(_path("performer_done.json"))) \
			and Time.get_ticks_msec() < end:
		# Back to the mark in each gap: the walk takes the performer off it.
		var tick := int((net.clock.tick - start) * Course.TICK_RATE / g.tick_rate)
		var s := _segment_at(maxi(tick, 0))
		if not s.is_empty() and tick < int(s.start) and not placed.has(s.name):
			placed[s.name] = true
			performer.controller.teleport(home, rad_to_deg(float(spot.yaw)), 0.0)
		await get_tree().physics_frame
	get_tree().quit(0)


func _run() -> void:
	var me_name := "client" if _o.role == "client" else str(_o.role)
	DirAccess.make_dir_recursive_absolute(_path("_frames"))
	_views = str(_o.views).split(",", false)
	if not await _until(func() -> bool: return FileAccess.file_exists(_path("server_ready.json")), 300.0):
		_fail("the server never came up")
		return
	_link = GSClientLink.new()
	_link.name = "Server"
	_link.player_name = BOT_NAME % 1 if _o.role == "performer" else LOOKER
	_link.transport_preference = "udp"
	_link.udp_address = "127.0.0.1:%d" % int(_o.port)
	add_child(_link)
	_link.connect_to_server(_link.udp_address)
	if not await _until(func() -> bool: return _link.is_playing(), 60.0):
		_fail("never connected")
		return
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("mouse_capture_override", true)
	add_child(_client)
	if str(_o.body) != "" and not await _until(_wear_body, 60.0):
		_fail("no client config to put the body in")
		return
	var ready := await _until(func() -> bool:
		var me: Node = _client.get("player")
		var net: Object = _client.get("net")
		var gate: Object = _client.get("gate")
		var them := _bot(0) if _client.get("game") != null else null
		return me != null and me.is_alive() and net != null and net.clock.is_synced() and (gate == null or gate.is_open()) \
				and them != null and them.figure != null and them.figure.skeleton() != null, 600.0)
	if not ready:
		var me: Node = _client.get("player")
		var gate: Object = _client.get("gate")
		_fail("never saw the performer: me=%s alive=%s holds=%s" % [me, me != null and me.is_alive(), gate.reasons() if gate != null else []])
		return
	if _o.role == "client":
		_make_cameras()
	else:
		_viewports["first"] = get_viewport()
		_input = _find_input(_client)
		if _input == null:
			_fail("no avatar action input")
			return
	await _settle()
	_note(me_name + "_ready.json", {})
	if not await _until(func() -> bool: return FileAccess.file_exists(_path("start.json")), 120.0):
		_fail("the course never started")
		return
	var start: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_path("start.json")))
	_start_tick = int(start.tick)
	_tick_rate = int(start.rate)
	process_priority = -100
	_recording = true
	RenderingServer.frame_pre_draw.connect(_on_pre_draw)
	RenderingServer.frame_post_draw.connect(_on_post_draw)
	var done := await _until(func() -> bool: return _course_tick(_o.role == "client") >= _length(), float(_o.limit))
	_recording = false
	_release()
	await _until(func() -> bool: return _pending == 0, 10.0)
	for job in _jobs:
		WorkerThreadPool.wait_for_task_completion(job)
	_lists_out()
	_note(me_name + "_done.json", {})
	_link.disconnect_from_server("done")
	print("motion_course %s: %s emotes=%d renderer=%s" % [_o.role, "OK" if done else "FAIL", _plan.size(),
			RenderingServer.get_video_adapter_name()])
	get_tree().quit(0 if done else 1)


## Deals [code]--body[/code] to every player this client draws: a free-for-all alternates the configured bodies by player id.
func _wear_body() -> bool:
	var game: Object = _client.get("game")
	var config: Object = game.get("config") if game != null else null
	if config == null:
		return false
	config.set("team_bodies", str(_o.body))
	return true


func _find_input(node: Node) -> Node:
	var script := node.get_script() as Script
	if script != null and script.resource_path.ends_with("gs_avatar_action_input.gd"):
		return node
	for child in node.get_children():
		var found := _find_input(child)
		if found != null:
			return found
	return null


## The performer's keys: the emote, forward, fire. The observer presses nothing (it plays [constant ON_FIGURE] itself).
func _process(_delta: float) -> void:
	if not _recording:
		return
	var performs: bool = _o.role == "performer"
	var tick := int(floor(_course_tick(not performs)))
	var segment := _segment_at(tick) if tick >= 0 else {}
	var t := tick - int(segment.get("start", 0))
	if segment.is_empty() or t < 0:
		_release()
		return
	if performs != (segment.kind == ON_FIGURE):
		_ask_when_due(segment, t)
	if not performs:
		return
	_hold_keys(t)
	var spot: Dictionary = Course.SPOTS[segment.spot]
	var sampler: Object = _client.get("_sampler")
	sampler.look_at_angles(rad_to_deg(float(spot.yaw)), 0.0)


func _ask_when_due(segment: Dictionary, t: int) -> void:
	for at: int in [ASK, AGAIN]:
		var due := int(segment.start) + at
		if t >= at and not _asked.has(due):
			_asked[due] = true
			ask_due.emit(segment, at)


func _on_ask_due(segment: Dictionary, at: int) -> void:
	if segment.kind == ON_FIGURE:
		_bot(0).figure.emote(HumanoidClips.NO)
		return
	_ask(str(segment.name), segment.kind, at == ASK and str(segment.name) == str(EMOTES[0][0]))


func _hold_keys(t: int) -> void:
	var held := PackedStringArray()
	if t >= WALK_FROM and t < WALK_TO:
		held.append("gs_fps_forward")
	if t >= FIRE_AT and t < FIRE_AT + 12:
		held.append(String(FcBindings.FIRE))
	for action in _held:
		if not held.has(action):
			Input.action_release(action)
	for action in held:
		if not _held.has(action):
			Input.action_press(action)
	_held = held


func _ask(id: String, kind: StringName, by_key: bool) -> void:
	var action := &""
	if by_key:
		for name: StringName in InputMap.get_actions():
			if String(name).ends_with("avatar_emote"):
				action = name
	if action != &"" and not InputMap.action_get_events(action).is_empty():
		var event := _key_press(action)
		event.pressed = true
		Input.parse_input_event(event)
		print("motion_course performer: %s by key %s" % [id, event.as_text()])
		return
	var entry: Dictionary = _input.call(&"request", kind, id)
	if entry.is_empty():
		printerr("motion_course performer: %s %s not played" % [kind, id])


## A copy of the action's first key, so pressing it leaves the binding alone.
func _key_press(action: StringName) -> InputEventKey:
	return InputMap.action_get_events(action)[0].duplicate() as InputEventKey


var _noted := -1


func _on_pre_draw() -> void:
	if _o.role != "client" or not _recording or _cameras.is_empty():
		return
	var tick := int(_course_tick(true))
	var them := _bot(0) if _client.get("game") != null else null
	var segment := _segment_at(maxi(0, tick))
	if segment.is_empty() or them == null or them.figure == null:
		return
	if tick / 30 != _noted:
		_noted = tick / 30
		var f: Node = them.figure
		print("motion_course pose: %s t=%d aim=%.1f action=%s overlay=%s hold=%s" % [segment.name, tick - int(segment.start),
				rad_to_deg(f.aim_pitch), f.action, f.overlay, f.hold])
	# The cameras follow the performer, so the walk during an emote stays framed.
	var at: Vector3 = Course.SPOTS[segment.spot].at
	at.x = them.global_position.x
	at.z = them.global_position.z
	Shot.place(_client, _cameras, at + Vector3.RIGHT * 0.4,
			Course.SPOTS[segment.spot], str(segment.name), 0.0)


func _on_post_draw() -> void:
	var tick := _course_tick(_o.role == "client")
	var segment := _segment_at(int(tick))
	if segment.is_empty() or tick < float(segment.start):
		return
	var wall := Time.get_ticks_usec() / 1.0e6
	for view: String in _viewports:
		_shot(str(segment.name), view, wall)


func _lists_out() -> void:
	for key: String in _lists:
		var rows: Array = _lists[key]
		var list := FileAccess.open(_path("_frames/%s/frames.txt" % key), FileAccess.WRITE)
		for i in rows.size():
			var hold: float = float(rows[i + 1][1]) - float(rows[i][1]) if i + 1 < rows.size() else 1.0 / 60.0
			list.store_line("file '%s'" % rows[i][0])
			list.store_line("duration %.6f" % clampf(hold, 0.001, 1.0))
		var span: float = float(rows[-1][1]) - float(rows[0][1])
		print("motion_course %s: %s %d frames %.1f fps" % [_o.role, key, rows.size(), (rows.size() - 1) / maxf(span, 0.001)])

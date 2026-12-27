extends "fc_client_view.gd"
## The solo client's offline bots, split out of [FcClient] so that file stays under the size gate.

const FcBotThreads := preload("fc_bot_threads.gd")
const FcLaunchCommands := preload("fc_launch_commands.gd")
const FcBotSpacing := preload("fc_bot_spacing.gd")


## The offline bots: the brain a server's bots run (FcBots, gs-bot), with the same
## `bot_difficulty`. Offline only; a server's bots are the server's.
##
## [b]Not the test fixture any more.[/b] This used to face the nearest player through any
## wall and hold the trigger under 40 m -- `headless_match`'s aimbot -- and a first play test
## died twelve times in ninety seconds to it. See FcBots.
func _drive_bots() -> void:
	var tick := game.current_tick()
	var driven: Array[FcPlayer] = []
	var minds: Array[FcBots.Mind] = []
	for id in _bots:
		var bot: FcPlayer = _bots[id]

		# A tool or suite that stages a bot (tools/screenshot_weapons.gd, headless_feel)
		# writes its `bot_move` and `bot_fire` itself; driving it here as well would
		# overwrite them every tick.
		if bot.get_meta(&"bot_scripted", false):
			continue

		var mind: FcBots.Mind = _bot_minds.get(id)
		if mind == null:
			mind = FcBots.Mind.new()
			mind.seed = int(id)
			_bot_minds[id] = mind
		driven.append(bot)
		minds.append(mind)
	# bot_threads (the server's cvar, or FcBotThreads.threads set by a tool): brains decide on worker threads.
	FcBots.rest_held(driven, minds, tick, game.tick_rate)
	var threaded: Array = FcBotThreads.think_all(game, driven, minds, tick, float(game.tick_rate)) if FcBotThreads.takes(driven.size()) else []
	for i in driven.size():
		var made: Array = threaded[i] if not threaded.is_empty() else FcBots.think(game, driven[i], minds[i], tick, float(game.tick_rate))
		driven[i].set_meta("bot_move", made[0])
		driven[i].set_meta("bot_fire", made[1])
	var moves: Array[GSFpsCommand] = []
	for body: FcPlayer in driven:
		moves.append(body.get_meta("bot_move"))
	FcBotSpacing.turn(game, driven, moves)
	for i in driven.size():
		driven[i].set_meta("bot_move", moves[i])


## Adds or removes offline bots until there are [param count], named from gs-bot's pool.
func _keep_offline_bots(count: int) -> void:
	var taken: Array = []
	for p in game.players():
		taken.append(p.display_name)
	var ids: Array = _bots.keys()
	var _kept := _bot_roster.keep(count, ids, _add_offline_bot, _remove_offline_bot, taken)


func _add_offline_bot(bot_name: String) -> int:
	var id := _next_bot_id
	_next_bot_id += 1
	var bot := game.add_player(id, bot_name)
	if not bot.ok:
		return 0
	var body := bot.value as FcPlayer
	body.set_meta(&"offline_bot", true)
	# A stock avatar, deterministic in the id, so an offline bot looks the same every launch
	# and different from the bot beside it.
	body.attach_body_mesh(
		Color.from_hsv(float(id - 100) / 6.0, 0.55, 0.85),
		FcAvatars.stock_avatar(StringName(FcGame.storage_key(body.player_id)))
	)
	_bots[body.player_id] = body
	return id


func _remove_offline_bot(id: int) -> void:
	_bots.erase(id)
	_bot_minds.erase(id)
	FcBots.forget(game, id)
	# As the server does for a leaver: its recorded eye goes, so no kill view plays from a gone bot.
	if solo_killview != null:
		solo_killview.forget(id)
	game.remove_player(id)


## The offline bots' ids, under the name the net bridge uses for the ones it hosts.
func bot_ids() -> Array:
	return _bots.keys()


## Whatever hosts this process's bots: the net bridge when connected, this client when solo.
func _bot_host() -> Object:
	return bridge if bridge != null else self


## How many bots a solo launch starts with: `-- --bots N`, else [member offline_bots], else (-1) [member FcConfig.solo_bots].
func _launch_bots() -> int:
	var args := OS.get_cmdline_user_args()
	var index := args.find("--bots")
	if index >= 0 and index + 1 < args.size() and args[index + 1].is_valid_int():
		return maxi(0, args[index + 1].to_int())
	return offline_bots if offline_bots >= 0 else _stored_config().solo_bots


## The game's config, or before the game is built (the sim host's launch, the first map) one read from its layers.
func _stored_config() -> FcConfig:
	if game != null:
		return game.config
	var config := FcConfig.new()
	FcConfig.make_binder(config, "user://cfg/arena.json").load_layers()
	return config


## `bot_difficulty` and every `bot_*` setting at the solo console, the names a server has;
## `bot_quota` too, counted the server's way (people + bots). `-- --bot_difficulty hard` at
## launch picks the preset before the first bot thinks.
func _bind_bot_console() -> void:
	var settings := GSBotSettings.of(game)
	var asked := _asked_difficulty()
	if asked != "":
		GSLog.result(CHANNEL, "bot difficulty for this match", settings.set_difficulty(asked))
	elif presentation != null and presentation.settings != null:
		# The menu's saved pick (General, Solo bots), and again whenever it is changed there.
		GSLog.result(CHANNEL, "bot difficulty from the settings", settings.set_difficulty(presentation.settings.get_string(&"solo_bot_difficulty", "medium")))
	if presentation != null and presentation.settings != null and not presentation.settings.changed.is_connected(_on_solo_bot_setting):
		presentation.settings.changed.connect(_on_solo_bot_setting)

	if presentation == null or presentation.local_console == null:
		return
	var local := presentation.local_console
	var _bound := settings.bind_console(local)
	var _crosshair_bound := game.combat_feel.bind_console(local, hud.crosshair if hud != null else null)
	local.add_var(&"bot_quota", "Players in a solo match, you included; the rest are bots (no fixed cap; each bot costs CPU).",
		func() -> Variant: return _bots.size() + 1,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int():
				return GSResult.fail(GSError.CODE_INVALID, "bot_quota takes a number")
			_keep_offline_bots(GSBotRoster.solo_wanted(maxi(0, text.to_int())))
			return GSResult.success(_bots.size() + 1)
	)
	local.add_var(&"sv_tickrate", "Ticks a second for this solo match (%d to %d); applies at once." % [FcGame.MIN_TICK_RATE, FcGame.MAX_TICK_RATE],
		func() -> Variant: return game.tick_rate,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			var rate := text.to_int()
			if not text.is_valid_int() or rate < FcGame.MIN_TICK_RATE or rate > FcGame.MAX_TICK_RATE:
				return GSResult.fail(GSError.CODE_INVALID, "sv_tickrate takes a number from %d to %d" % [FcGame.MIN_TICK_RATE, FcGame.MAX_TICK_RATE])
			# Loaded here, not preloaded: it names the server module, and a client that never changes the rate should not compile that.
			var _moved: bool = (load(FcPaths.rebase("res://game/fc_tick_retier.gd")) as GDScript).new().apply(game, null, rate)
			return GSResult.success(game.tick_rate)
	)


## The difficulty this one match was started with: `--bot_difficulty`, else the start menu's. Empty for the saved one.
static func _asked_difficulty() -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find("--bot_difficulty")
	if index >= 0 and index + 1 < args.size():
		return args[index + 1]
	var path := FcSimHost.START_OPTIONS
	return str(load(path).value("bot_difficulty", "")) if ResourceLoader.exists(path) else ""


## Runs the `+name value` console lines of a solo launch (`-- +bot_quota 8 +profiler_overlay 1`),
## each as soon as the local console knows its name. See `fc_launch_commands.gd`.
func _run_launch_commands() -> void:
	# Said once per solo start: an exported build that lost its library runs the script
	# twins without a word, and that is a different thing to measure.
	GSLog.info(CHANNEL, "GS sim native modules: %s" % [GSSim.loaded()])
	if presentation == null or presentation.local_console == null:
		return
	var lines := FcLaunchCommands.parse(OS.get_cmdline_user_args())
	if lines.is_empty():
		return
	var runner := FcLaunchCommands.new()
	runner.name = "LaunchCommands"
	add_child(runner)
	var _waiting := runner.start(presentation.local_console, lines)


## The menu's Bot difficulty (General, Solo bots) onto this match's bots, as it is changed.
## A method rather than a lambda, so the connection goes when the client does.
func _on_solo_bot_setting(key: StringName, value: Variant, _why: StringName) -> void:
	var settings := GSBotSettings.of(game) if game != null else null
	if key == &"solo_bot_difficulty" and settings != null and str(value) != settings.difficulty():
		GSLog.result(CHANNEL, "bot difficulty from the menu", settings.set_difficulty(str(value)))


## Solo on the server process (FcSimHost): what [method _bind_bot_console] and the launch lines
## do in this process is asked of that one. The saved difficulty goes once the server answers.
func _bind_host_console() -> void:
	var late := _late_start_map()
	if late != &"":
		gate.hold(&"start_map", "Loading the map")
	# An ask before the server knows this player is from nobody: wait for the join.
	while player == null and is_inside_tree():
		await get_tree().process_frame
	if not is_inside_tree():
		return
	host_console = FcHostConsole.new()
	host_console.name = "HostConsole"
	add_child(host_console)
	await host_console.attach(bridge, presentation.console if presentation != null else null,
		presentation.local_console if presentation != null else null)
	# The server process is recorded over the same window as this client (F10), its report as `server-profile-*`.
	var companion := FcSimHost.profiler_companion()
	if companion != null:
		companion.call(&"attach", host_console, host_console.ask)
	var args := OS.get_cmdline_user_args()
	var settings: Object = presentation.settings if presentation != null else null
	var difficulty := _asked_difficulty()
	if difficulty == "" and settings != null:
		difficulty = str(settings.call(&"get_string", &"solo_bot_difficulty", "medium"))
	if difficulty != "":
		GSLog.result(CHANNEL, "bot difficulty to the solo server", await host_console.ask("bot_difficulty %s" % difficulty))
	if settings != null and not settings.changed.is_connected(_on_host_bot_setting):
		settings.changed.connect(_on_host_bot_setting)
	if late != &"":
		await _start_on_hosted_map(late)
	host_console.run_launch_commands(args)


## The map a solo game was asked to start on when it is a pack nobody has mounted, else "": the server process boots
## its default map then, and [method _start_on_hosted_map] changes to this one.
func _late_start_map() -> StringName:
	var start := StringName(FcSimHost.asked_map_id())
	if start == &"" or FcMap.by_id(start) != null:
		return &""
	if _catalogue().get_map(start) == null:
		GSLog.warn(CHANNEL, "the solo start map is not a map this game lists", {"map": start})
		return &""
	return start


## Fetches [param start] with its progress on the cover and changes the server process to it, as a pick in M does, with
## the chosen mode: the default map may not host it.
func _start_on_hosted_map(start: StringName) -> void:
	# The client turns its own processing on once it is set up; a change before that would meet half of it.
	while is_inside_tree() and not is_processing():
		await get_tree().process_frame
	if not is_inside_tree():
		return
	var mode := FcSimHost.start_mode(StringName(FcSimHost._arg("--mode")))
	var changed: GSResult = await _change_on_host("map:%s" % start, "mode:%s" % mode if mode != &"" else "")
	gate.release(&"start_map")
	GSLog.result(CHANNEL, "solo start map %s" % start, changed)
	if not changed.ok and hud != null:
		hud.notice(changed.error.message)


func _on_host_bot_setting(key: StringName, value: Variant, _why: StringName) -> void:
	if key == &"solo_bot_difficulty" and host_console != null:
		GSLog.result(CHANNEL, "bot difficulty from the menu", await host_console.ask("bot_difficulty %s" % str(value)))


## M under the server process: the pack fetched here first (one user:// for both), then the change asked for.
func _change_on_host(id: String, picked_mode: String) -> GSResult:
	var map_id := id.substr(4) if id.begins_with("map:") else "-"
	var mode_id := id.substr(5) if id.begins_with("mode:") else (picked_mode.substr(5) if picked_mode.begins_with("mode:") else "-")
	if map_id != "-" and _catalogue().get_map(StringName(map_id)) != null:
		var fetched: GSResult = await _fetch_picked(StringName(map_id))
		if not fetched.ok:
			return fetched
	var changed: GSResult = await host_console.ask("host_change %s %s" % [map_id, mode_id])
	return GSResult.success(StringName(id)) if changed.ok else changed

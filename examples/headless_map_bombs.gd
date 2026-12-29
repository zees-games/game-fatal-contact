extends Node

const FcGame := preload("../game/fc_game.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")

## A Day of Defeat map's bomb targets through the whole game: the bombing side plants, the other side may not, the
## charge goes off and gives the point, a defused one does not, and the next round starts whole.
##
## [codeblock]
## godot --headless --path . res://examples/headless_map_bombs.tscn [-- --map strand]
## [/codeblock]

const TICK_RATE := 64
const TIME_LIMIT := 600.0

## The map played: daybreak, or the one after `--map`.
var _map := &"daybreak"
var _checks := 0
var _failed := 0
var _game: FcGame = null
var _mio = null
var _target: GSMapBombTarget = null
var _at := Vector3.ZERO
## The bombing side, a player of it and one of the other side.
var _team := 0
var _bomber := 0
var _other := 0
## Every line announced to the players.
var _heard := []


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var args := OS.get_cmdline_user_args()
	if args.find("--map") >= 0 and args.find("--map") + 1 < args.size():
		_map = StringName(args[args.find("--map") + 1])
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> bool:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])
	return condition


func _quit() -> void:
	if _game != null:
		remove_child(_game)
		_game.queue_free()
		await get_tree().process_frame
	print("%d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _play(seconds: float, until: Callable = Callable()) -> void:
	for i in int(seconds * TICK_RATE):
		_game.tick({})
		if until.is_valid() and until.call():
			return
		if i % 32 == 0:
			await get_tree().process_frame


## Sets player [param id] beside the target, alive, so that its key holds.
func _stand(id: int) -> void:
	await _play(15.0, func() -> bool: return _game.player_for(id).is_alive())
	_game.player_for(id).controller.teleport(_at + Vector3(0.6, 0.1, 0.0))


func _run() -> void:
	if not FcImportedMaps.has(_map):
		print("  skip  %s is not linked (fc-dm-maps)" % _map)
		get_tree().quit(0)
		return
	if FcBspMap.world_prefix(String(_map)).is_empty():
		print("  skip  %s has no converted world here (its .bin is git ignored)" % _map)
		get_tree().quit(0)
		return
	if await _open() and _pick_target():
		await _plant_and_defuse()
		await _explode()
		_restart_round()
		await _bots_plant_and_defuse()
	_quit()


## A live control point round with one player a side; false when there is none.
func _open() -> bool:
	_game = FcGame.new()
	_game.tick_rate = TICK_RATE
	_game.headless = true
	_game.register_service = false
	_game.mode = FcMode.control_point()
	_game.time_limit_sec = TIME_LIMIT
	add_child(_game)
	var res := _game.setup(FcMap.by_id(_map))
	if not _check(res.ok, "a control point game sets up on %s" % _map, str(res.error)):
		return false
	_game.start(0)
	var _a := _game.add_player(901, "One")
	var _b := _game.add_player(902, "Two")
	_game.match_node.rules.warmup_sec = 0.0
	_game.match_node.rules.countdown_sec = 0.0
	_game.match_node.rules.min_players = 1
	_game.freeze_sec = 0.0
	await _play(20.0, func() -> bool: return _game.match_node.is_live())
	_check(_game.match_node.is_live(), "the round goes live")
	return _check(_game.map_io != null, "a map whose only logic is bomb targets runs its logic")


func _pick_target() -> bool:
	_mio = _game.map_io
	for e: GSMapEntity in _mio.world.io.entities:
		if e is GSMapBombTarget and e.use_state() != &"":
			_target = e
			break
	if not _check(_target != null, "the map has a bomb target"):
		return false
	_at = _target.origin(_mio.world.io)
	_team = _mio.side_of(_target.bombing_team())
	_bomber = 901 if _game.team_of(901) == _team else 902
	_other = 1803 - _bomber
	_game.ctf_announced.connect(func(text: String) -> void: _heard.append(text))
	return _check(_team > 0 and _game.team_of(_bomber) == _team and _game.team_of(_other) != _team, "one player per side", "bombers are side %d" % _team)


func _press(id: int) -> void:
	var _res: GSResult = _mio.use.press_entity(_target.index, id, id, _at, _mio.source_team_of(_game.team_of(id)))


func _plant_and_defuse() -> void:
	var use: GSMapUse = _mio.use
	await _stand(_bomber)
	await _stand(_other)
	_press(_other)
	await _play(use.plant_time + 0.2)
	_check(_heard.is_empty(), "the defending side cannot plant", str(_heard))
	_press(_bomber)
	await _play(use.plant_time * 0.5)
	_mio.release_for(_bomber)
	await _play(use.plant_time)
	_check(_heard.is_empty(), "a key let go of early plants nothing", str(_heard))
	await _stand(_bomber)
	_press(_bomber)
	await _play(use.plant_time + 0.2)
	_check(_heard.size() == 1 and String(_heard[0]).contains("planted"), "the bombing side plants, and everybody hears it", str(_heard))
	await _stand(_other)
	_press(_other)
	await _play(use.defuse_time - 0.5)
	_check(_heard.size() == 1, "not before its time is over", str(_heard))
	await _play(0.7)
	_check(_heard.size() == 2 and String(_heard[1]).contains("defused"), "the other side takes it off", str(_heard))


func _explode() -> void:
	await _stand(_bomber)
	_press(_bomber)
	var events := []
	var inner: Callable = _mio.world.io.event_fn
	_mio.world.io.event_fn = func(kind: String, data: Dictionary) -> void:
		if kind == "bomb_exploded":
			events.append(data)
		inner.call(kind, data)
	var rules: GSMatchRules = _game.match_node.rules
	var seconds := rules.time_limit_sec
	await _play(25.0, func() -> bool: return not events.is_empty())
	if not _check(events.size() == 1, "the charge goes off", str(_heard)):
		return
	var data: Dictionary = events[0]
	var obj: GSObjective = _mio.rounds._objective_at(int(data["point"]))
	_check(int(data["point"]) < 0 or obj != null, "its control point is one of the arena's", str(data))
	if obj != null:
		await _play(1.0)
		_check(obj.owner_team == _team or not _game.match_node.is_live(), "the blast gives the point to the bombers, and it stays theirs", "%d" % obj.owner_team)
	if float(data["add_seconds"]) > 0.0:
		_check(is_equal_approx(rules.time_limit_sec, seconds + float(data["add_seconds"])), "the clock gains the target's seconds",
			"%.0f from %.0f" % [rules.time_limit_sec, seconds])


func _restart_round() -> void:
	_mio.rounds._restart()
	_check(is_equal_approx(_game.match_node.rules.time_limit_sec, TIME_LIMIT), "a restart takes the added seconds back", "%.0f" % _game.match_node.rules.time_limit_sec)
	_check(_target.use_state_for(_mio.source_team_of(_team)) != &"", "and the target can be bombed again")


## Nobody presses a key here: a player marked as a bot does what its side can do where it stands.
func _bots_plant_and_defuse() -> void:
	if not ClassDB.class_exists(&"GSSimMapBombs"):
		print("  skip  bots at bomb targets: this gs-sim has no GSSimMapBombs (API 308)")
		return
	var io: GSMapIO = _mio.world.io
	var goal: Variant = _mio.rounds.bombs.goal(_target.wins(io))
	_check(goal != null or _target.wins(io) < 0, "a bot is sent to the target that wins the point", str(goal))
	_heard.clear()
	await _stand(_bomber)
	await _play(_mio.use.plant_time + 1.5)
	_check(_heard.is_empty(), "a person who only stands at it plants nothing", str(_heard))
	_game.player_for(_bomber).set_meta(&"offline_bot", true)
	await _play(_mio.use.plant_time + 1.5, func() -> bool: return not _heard.is_empty())
	_check(_heard.size() == 1 and String(_heard[0]).contains("planted"), "a bot that stands at it plants by itself", str(_heard))
	_heard.clear()
	_game.player_for(_other).set_meta(&"offline_bot", true)
	await _stand(_other)
	await _play(_mio.use.defuse_time + 1.5, func() -> bool: return not _heard.is_empty())
	_check(_heard.size() == 1 and String(_heard[0]).contains("defused"), "and a bot of the other side takes it off", str(_heard))

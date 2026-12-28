extends Node

const FcGame := preload("../game/fc_game.gd")
const FcControlPoints := preload("../game/fc_control_points.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")

## A Day of Defeat map's bomb targets through the whole game: the bombing side plants, the other side may not, the
## charge goes off and gives the point, a defused one does not, and the next round starts whole.
##
## [codeblock]
## godot --headless --path . res://examples/headless_map_bombs.tscn
## [/codeblock]

const TICK_RATE := 64
const MAP := &"daybreak"
const TIME_LIMIT := 600.0

var _checks := 0
var _failed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> bool:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])
	return condition


func _quit() -> void:
	print("%d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _play(game: FcGame, seconds: float, until: Callable = Callable()) -> void:
	for i in int(seconds * TICK_RATE):
		game.tick({})
		if until.is_valid() and until.call():
			return
		if i % 32 == 0:
			await get_tree().process_frame


func _run() -> void:
	if not FcImportedMaps.has(MAP):
		print("  skip  %s is not linked (fc-dm-maps)" % MAP)
		get_tree().quit(0)
		return
	var game := FcGame.new()
	game.tick_rate = TICK_RATE
	game.headless = true
	game.register_service = false
	game.mode = FcMode.control_point()
	game.time_limit_sec = TIME_LIMIT
	add_child(game)
	var res := game.setup(FcMap.by_id(MAP))
	if not _check(res.ok, "a control point game sets up on %s" % MAP, str(res.error)):
		_quit()
		return
	game.start(0)
	var _a := game.add_player(901, "One")
	var _b := game.add_player(902, "Two")
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.match_node.rules.min_players = 1
	game.freeze_sec = 0.0
	await _play(game, 20.0, func() -> bool: return game.match_node.is_live())
	_check(game.match_node.is_live(), "the round goes live")
	var mio = game.map_io
	if not _check(mio != null, "a map whose only logic is bomb targets runs its logic"):
		_quit()
		return
	var target: GSMapEntity = null
	for e: GSMapEntity in mio.world.io.entities:
		if e.classname == "dod_bomb_target" and int(mio.rounds._points.values().find(e.index)) < 0 and target == null:
			target = e
	if not _check(target != null, "the map has a bomb target"):
		_quit()
		return
	var team: int = mio.side_of(target.call(&"bombing_team"))
	var bomber := 901 if game.team_of(901) == team else 902
	var other := 1803 - bomber
	_check(team > 0 and game.team_of(bomber) == team and game.team_of(other) != team, "one player per side", "bombers are side %d" % team)

	var heard := []
	game.ctf_announced.connect(func(text: String) -> void: heard.append(text))
	var use: GSMapUse = mio.use
	var at: Vector3 = target.origin(mio.world.io)
	var _no := use.press_entity(target.index, other, other, at, mio.source_team_of(game.team_of(other)))
	await _play(game, 0.2)
	_check(heard.is_empty(), "the defending side cannot plant", str(heard))
	var _yes := use.press_entity(target.index, bomber, bomber, at, mio.source_team_of(team))
	await _play(game, 0.2)
	_check(heard.size() == 1 and String(heard[0]).contains("planted"), "the bombing side plants, and everybody hears it", str(heard))
	await _play(game, 2.0)
	var _off := use.press_entity(target.index, other, other, at, mio.source_team_of(game.team_of(other)))
	await _play(game, 0.2)
	_check(heard.size() == 2 and String(heard[1]).contains("defused"), "the other side takes it off", str(heard))

	await _play(game, 2.0)
	var _again := use.press_entity(target.index, bomber, bomber, at, mio.source_team_of(team))
	var events := []
	var inner: Callable = mio.world.io.event_fn
	mio.world.io.event_fn = func(kind: String, data: Dictionary) -> void:
		if kind == "bomb_exploded":
			events.append(data)
		inner.call(kind, data)
	var seconds: float = game.match_node.rules.time_limit_sec
	await _play(game, 25.0, func() -> bool: return not events.is_empty())
	if _check(events.size() == 1, "the charge goes off", str(heard)):
		var data: Dictionary = events[0]
		var obj: GSObjective = mio.rounds._objective_at(int(data["point"]))
		_check(int(data["point"]) < 0 or obj != null, "its control point is one of the arena's", str(data))
		if obj != null:
			await _play(game, 1.0)
			_check(obj.owner_team == team or not game.match_node.is_live(), "the blast gives the point to the bombers, and it stays theirs", "%d" % obj.owner_team)
		if float(data["add_seconds"]) > 0.0:
			_check(is_equal_approx(game.match_node.rules.time_limit_sec, seconds + float(data["add_seconds"])), "the clock gains the target's seconds",
				"%.0f from %.0f" % [game.match_node.rules.time_limit_sec, seconds])
	mio.rounds._restart()
	_check(is_equal_approx(game.match_node.rules.time_limit_sec, TIME_LIMIT), "a restart takes the added seconds back", "%.0f" % game.match_node.rules.time_limit_sec)
	_check(target.call(&"use_state_for", mio.source_team_of(team)) != &"", "and the target can be bombed again")
	_quit()

extends RefCounted
## A converted map's rounds in the arena: its logic starts afresh with every round, a control point or flag map holds its
## gates (and the objectives) for its setup time, and the map hears every capture, flag and win (docs/modes.md, gs-map docs/io.md).

const CHANNEL := "arena.map_io"
const FcControlPoints := preload("fc_control_points.gd")
const FcMapSpawns := preload("fc_map_spawns.gd")
const FcMapBombs := preload("fc_map_bombs.gd")
## The map entities a manifest that does not name its points' entities is matched to, by the nearest.
const POINT_CLASSES: Array[String] = ["team_control_point", "dod_control_point"]

var game = null
## The MapIo node this belongs to ([code]fc_map_io.gd[/code]), which owns it.
var node = null
## The map tick the longest running setup ends on, on the host and on a client; 0 when none runs.
var until := 0
## Which spawns the sides use ([code]fc_map_spawns.gd[/code]); null on a client.
var spawns = null
## The bots' part in the map's bomb targets.
var bombs: FcMapBombs = null

## Setup timers running: entity index to the map tick it ends on.
var _running := {}
## Reset since the last round went live, so a countdown that is called off opens the gates again.
var _fresh := false
## Point id to map entity index.
var _points := {}
## A bomb added seconds to the round's clock, taken back at the next restart.
var _extended := false


func _init(p_game, p_node) -> void:
	game = p_game
	node = p_node
	node.world.io.event_fn = _on_event
	bombs = FcMapBombs.new(node.world.io)
	for row: Dictionary in FcControlPoints.points_of(game.map):
		var named := int(row.get("entity", -1))
		_points[row["id"]] = named if named >= 0 else _nearest(row["at"])
	if game.is_authority:
		game.match_state_changed.connect(_on_match_state)
		spawns = FcMapSpawns.new(game, node.world.io)
		spawns.open()
		open()


## The match is built after its map: its round's end is heard, and its spawn points go to the sides the map's logic gave them.
func bind_match() -> void:
	game.match_node.round_ended.connect(_on_round_ended)
	spawns.apply()


## Lets every setup gate go at once: outside a control point or flag round nobody waits for a setup phase, and no spawn room is one side's own.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func open() -> void:
	var io: GSMapIO = node.world.io
	GSMapRound.open(io)
	if not _has_setup():
		for e: GSMapEntity in io.entities:
			if e is GSMapTeamBarrier:
				(e as GSMapTeamBarrier).aim(io, 0)


## Seconds of setup left, 0 when none runs.
func setup_left() -> float:
	if until <= 0:
		return 0.0
	var io: GSMapIO = node.world.io
	return maxf(float(until - io.now) / float(io.rate), 0.0)


## The map's clock went to another rate: its ticks count [param r] times as many.
func rescale(r: float) -> void:
	until = roundi(float(until) * r)
	for entity: int in _running.keys():
		_running[entity] = roundi(float(_running[entity]) * r)


# hot-script: rules runs on an event: match state and captures. Per-tick work here: WRITE IT IN RUST.
func _has_setup() -> bool:
	return game.mode != null and game.mode.objective_layout in [&"cp", &"ctf"]


func _on_match_state(_from: GSMatch.State, to: GSMatch.State) -> void:
	match to:
		GSMatch.State.COUNTDOWN:
			_restart()
			_fresh = true
			if not _has_setup():
				open()
		GSMatch.State.LIVE:
			if not _fresh:
				_restart()
			var was_open := _fresh and not _has_setup()
			_fresh = false
			if not was_open:
				_go_live()
		GSMatch.State.IDLE, GSMatch.State.WARMUP:
			if _fresh:
				_fresh = false
				open()


## A side that held out until the clock did hears it as a win; a sweep has said so already.
# hot-script: rules once a round
func _on_round_ended(_number: int, winner: int, outcome: GSMatchRules.Outcome) -> void:
	if winner > 0 and outcome == GSMatchRules.Outcome.TIME and game.mode.objective_layout == &"cp":
		won(winner)
		game.ctf_announced.emit("Every point was held")


func _restart() -> void:
	if _extended:
		_extended = false
		game.apply_match_limits()
	_running.clear()
	until = 0
	game.setup_until = 0
	var res: GSResult = GSMapRound.restart(node.world.io, node.world.volumes)
	if not res.ok:
		GSLog.warn(CHANNEL, "a map's logic would not start afresh", {"map": String(game.map.id), "why": res.error.message})
	spawns.open()


# hot-script: rules runs when maps are listed, built, baked or loaded. Per-tick work here: WRITE IT IN RUST.
func _go_live() -> void:
	if not _has_setup():
		open()
		return
	GSMapRound.begin(node.world.io, game.setup_sec, false, true)
	var left := setup_left()
	if left <= 0.0:
		return
	# The setup is not taken out of the round's time.
	game.apply_match_limits()
	if game.match_node.rules.time_limit_sec > 0.0:
		game.match_node.rules.time_limit_sec += left
	GSLog.info(CHANNEL, "setup", {"map": String(game.map.id), "seconds": left})


## The map asks for the round to be won, or gives a point away, in a few maps with several stages; the arena's own sweep decides that, so only the phases and the bombs are followed.
# hot-script: rules runs when maps are listed, built, baked or loaded. Per-tick work here: WRITE IT IN RUST.
func _on_event(kind: String, data: Dictionary) -> void:
	if kind == "team_spawn" and spawns != null:
		spawns.heard()
	if kind.begins_with("bomb_"):
		_bomb(kind, data)
	if kind != "round_phase":
		return
	if int(data["phase"]) == GSMapRoundTimer.PHASE_SETUP:
		_running[int(data["entity"])] = int(data["ends"])
	else:
		_running.erase(int(data["entity"]))
	until = 0
	for at: int in _running.values():
		until = maxi(until, at)
	if game.is_authority:
		game.setup_until = game.current_tick() + until - node.world.io.now if until > 0 else 0


## A charge was set on a bomb target, taken off, or went off: everybody hears it, and a blast that wins a control point
## gives it to the bombers and adds the target's seconds to a timed round.
# hot-script: rules when a bomb is planted, defused or goes off
func _bomb(kind: String, data: Dictionary) -> void:
	if not game.is_authority:
		return
	if kind != "bomb_exploded":
		var who: Variant = data["by"]
		var player = game.player_for(int(who)) if who != null else null
		var name: String = String(player.display_name) if player != null else "Somebody"
		game.ctf_announced.emit("%s planted a charge: %d seconds" % [name, int(data["fuse"])] if kind == "bomb_planted" else "%s defused the charge" % name)
		return
	var added := float(data["add_seconds"])
	if _has_setup() and game.match_node.is_live():
		if added > 0.0 and game.match_node.rules.time_limit_sec > 0.0:
			game.match_node.rules.time_limit_sec += added
			_extended = true
		if int(data["point"]) >= 0 and FcControlPoints.give(_objective_at(int(data["point"])), node.side_of(int(data["team"]))):
			return
	game.ctf_announced.emit("The charge went off")


## Point [param id] of the arena went to [param team].
func captured(id: StringName, team: int, by: String) -> void:
	GSMapRound.point_captured(node.world.io, entity_of(id), node.source_team_of(team), _who(by))
	var before := until
	spawns.captured(entity_of(id), node.source_team_of(team))
	# A won stage holds the next one's gates for its own setup, which is not taken out of the round's time either.
	if until > before and game.match_node.is_live() and game.match_node.rules.time_limit_sec > 0.0:
		game.match_node.rules.time_limit_sec += setup_left()
		_extended = true


## A capture of point [param id] began ([param going]) or was broken off.
func capturing(id: StringName, team: int, by: String, going: bool) -> void:
	if going:
		GSMapRound.capture_started(node.world.io, entity_of(id), node.source_team_of(team), _who(by))
	else:
		GSMapRound.capture_broken(node.world.io, entity_of(id), node.source_team_of(team), _who(by))


func won(team: int) -> void:
	if node.source_team_of(team) != 0:
		GSMapRound.round_won(node.world.io, node.source_team_of(team), spawns.stages.stage_index() if spawns.stages != null else -1)


## The flag of [param team] was taken, dropped, returned or captured.
# hot-script: rules when a flag is taken, dropped, returned or captured
func flag(team: int, what: StringName, by: String) -> void:
	var said: String = {&"taken": "pickup", &"dropped": "drop", &"returned": "return", &"captured": "capture"}.get(what, "")
	if said != "":
		GSMapRound.flag_event(node.world.io, node.source_team_of(team), said, _who(by))


# hot-script: rules when a point or flag changes, never in a tick
func _who(by: String) -> Variant:
	return int(by) if by.is_valid_int() else null


## The map entity of an arena point: the one the converter named, else the nearest on the plan; -1 when the map has none.
# hot-script: rules a lookup
func entity_of(id: StringName) -> int:
	return int(_points.get(id, -1))


## The arena's objective for map point entity [param index]; null in a mode without control points.
# hot-script: rules when a bomb goes off
func _objective_at(index: int) -> GSObjective:
	if game.objectives == null or game.objectives.manager == null or game.mode.objective_layout != &"cp":
		return null
	var rows: Array = FcControlPoints.points_of(game.map)
	var at := rows.find_custom(func(row: Dictionary) -> bool: return entity_of(row["id"]) == index)
	return game.objectives.manager.objective(rows[at]["id"]) if at >= 0 else null


func _nearest(at: Vector3) -> int:
	var best := -1
	var best_d := INF
	for e: GSMapEntity in node.world.io.entities:
		if e.classname in POINT_CLASSES:
			var from: Vector3 = e.origin(node.world.io)
			var d := Vector2(from.x - at.x, from.z - at.z).length_squared()
			if d < best_d:
				best_d = d
				best = e.index
	return best

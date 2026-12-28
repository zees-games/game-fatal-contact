extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcModes := preload("../game/fc_modes.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcControlPoints := preload("../game/fc_control_points.gd")
const Reach := preload("spawn_routes_reach.gd")
const Gates := preload("map_gates.gd")

## Every linked control point and flag map: each team walks from each of its spawns to an objective through doors that open for it,
## and what a map opens when its setup phase ends stays shut until then. `-- --shard mN` deals the maps into SHARDS, `-- <map>...` picks maps.

const TICK_RATE := 64
const SHARDS := 8
const RED := 11
const BLUE := 12
const SIDES: Dictionary[int, String] = {1: "red", 2: "blue"}
const FAR := Vector3(0.0, 4000.0, 0.0)
## Long enough to see a gate move early, short enough for eighty maps.
const SETUP_SEC := 12.0
## Seconds after the setup in which a gate has to have moved.
const OPENS_WITHIN := 8.0

var _map := ""
var _began := 0
var _ended := 0


func _failure_prefix() -> String:
	return "" if _map == "" else _map + ": "


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _run() -> void:
	if GSGameShardArgs.is_merge():
		var logs := GSGameShardArgs.merge_logs()
		var gone := GSGameShardArgs.missing(logs)
		_check(logs.size() == SHARDS and gone.is_empty(), "every shard's log is there (%d logs)" % logs.size(), "missing %s" % [gone])
		_report(1)
		return
	var shard := GSGameShardArgs.shard()
	var wanted := PackedStringArray() if shard != "" else OS.get_cmdline_user_args()
	var ids := []
	for id: StringName in FcMap.imported_ids():
		if wanted.is_empty() or wanted.has(String(id)):
			ids.append(id)
	for id: StringName in GSGameShardArgs.slice(ids, shard, SHARDS):
		var map = FcMap.imported(id)
		if map == null or FcBspMap.world_prefix(String(id), map.manifest_path.get_base_dir()).is_empty():
			continue
		var mode := _mode_of(map)
		if mode == &"":
			continue
		_map = String(id)
		_began += 1
		await _route(map, mode)
		await _gates(id, mode)
		_ended += 1
		_map = ""
	if _began == 0:
		print("  note: no converted control point or flag map is linked here")
	_report_sections(_began, _ended, _began)


func _mode_of(map) -> StringName:
	for m: StringName in [&"cp", &"ctf"]:
		if map.modes.has(String(m)) and not map.unplayable_modes.has(String(m)):
			return m
	return &""


func _start(map, mode: StringName, setup_sec: float) -> FcGame:
	var game := FcGame.new()
	game.name = "G"
	game.tick_rate = TICK_RATE
	game.headless = true
	game.is_authority = true
	game.register_service = false
	game.freeze_sec = 0.0
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.setup_sec = setup_sec
	game.mode = FcModes.by_id(mode)
	add_child(game)
	var made: GSResult = game.setup(map)
	if not _check(made.ok, "the match sets up", "" if made.ok else made.error.message):
		game.queue_free()
		return null
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.start(0)
	var _a := game.add_player(RED, "R", 1)
	var _b := game.add_player(BLUE, "B", 2)
	return game


func _route(map, mode: StringName) -> void:
	var game := _start(map, mode, 0.0)
	if game == null:
		await get_tree().physics_frame
		return
	await hold(game, {RED: FAR, BLUE: FAR}, 12.0)
	var walked := {1: {}, 2: {}}
	await _walk_sides(game, map, mode, walked, "")
	if mode == &"cp" and game.map_io != null:
		for team: int in [2, 1]:
			# each side works outwards from its own end, the order the line is locked in: red from the first point, blue from the last
			var points := FcControlPoints.points_of(map).duplicate()
			if team == 2:
				points.reverse()
			for p: Dictionary in points:
				game.map_io.rounds.captured(p["id"], team, "")
				# a won stage holds its next gates for a setup of its own, which starts once its outputs have fired
				await hold(game, {RED: FAR, BLUE: FAR}, 2.0, true)
				while game.map_io.rounds.setup_left() > 0.1:
					await hold(game, {RED: FAR, BLUE: FAR}, 0.25, true)
				await hold(game, {RED: FAR, BLUE: FAR}, 4.0, true)
				# a map may free the new spawn's doors some seconds after the capture (15 on cp-gold-rush)
				for k in 24:
					if game.map_io.world.io.pending() > 0:
						await hold(game, {RED: FAR, BLUE: FAR}, 0.5, true)
				await _walk_sides(game, map, mode, walked, " once %s holds %s" % [SIDES[team], p["id"]])
	game.queue_free()
	await get_tree().physics_frame


## Walks every spawn the sides use now that was not walked before.
func _walk_sides(game: FcGame, map, mode: StringName, walked: Dictionary, when: String) -> void:
	for team: int in [1, 2]:
		var side: String = SIDES[team]
		var fresh := []
		for i in game._spawn_points.size():
			var point: GSSpawnPoint = game._spawn_points[i]
			if point.enabled and point.tags.has(StringName(side)) and not walked[team].has(i):
				fresh.append(i)
		if fresh.is_empty():
			if when == "":
				_check(false, "%s has a spawn" % side)
			continue
		var goals := _goals(map, mode, team)
		if not _check(not goals.is_empty(), "%s has an objective to go to" % side):
			continue
		var reach := Reach.new(self, game, RED if team == 1 else BLUE, goals)
		var stuck := PackedStringArray()
		for i: int in fresh:
			walked[team][i] = true
			var from: Vector3 = map.spawns[i].origin
			if not await reach.walks_out(from):
				stuck.append("%d at %s%s" % [i, from.snapped(Vector3.ONE * 0.1), reach.why])
		_check(stuck.is_empty(), "%s walks out of %d spawns%s (%s)" % [side, fresh.size(), when, reach.describe()],
			"%d stuck: %s" % [stuck.size(), "; ".join(stuck.slice(0, 6))])
		if stuck.size() < fresh.size():
			_check(reach.reached, "and on to an objective of %s%s" % [side, when])


func _goals(map, mode: StringName, team: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if mode == &"cp":
		for p: Dictionary in FcControlPoints.points_of(map):
			out.append({"at": p["at"], "radius": maxf(float(p["radius"]), 1.5)})
		return out
	for tag: Variant in map.flag_homes:
		if FcControlPoints.team_of_tag(String(tag)) != team:
			out.append({"at": map.flag_homes[tag], "radius": 1.5})
	return out


## Ticks the game for [param seconds] with every player of [param places] kept at his place; eight ticks to a physics frame when [param fast].
func hold(game: FcGame, places: Dictionary, seconds: float, fast := false) -> void:
	for k in maxi(1, int(seconds * TICK_RATE)):
		for id: int in places:
			var p = game.player_for(id)
			if p.is_alive():
				p.controller.state.position = places[id]
				p.controller.state.velocity = Vector3.ZERO
			else:
				var _r := game.respawn_player(id)
		game.tick({})
		if not fast or k % 8 == 7:
			await get_tree().physics_frame


func _gates(id: StringName, mode: StringName) -> void:
	var game := _start(FcMap.imported(id), mode, SETUP_SEC)
	if game == null:
		return
	if game.map_io != null:
		await _watch_gates(game)
	game.queue_free()
	await get_tree().physics_frame


func _watch_gates(game: FcGame) -> void:
	var io: GSMapIO = game.map_io.world.io
	var gates := Gates.opened_by_setup(io)
	var moved_early := {}
	var places := {RED: FAR, BLUE: FAR}
	await hold(game, places, 0.5)
	if game.map_io.rounds.setup_left() <= 0.0:
		_check(gates.is_empty(), "its gates have a setup phase to wait for", "%d gates, no setup running" % gates.size())
		return
	var shut := Gates.states(io, gates)
	while game.map_io.rounds.setup_left() > 0.1:
		await hold(game, places, 0.05, true)
		var now := Gates.states(io, gates)
		for e: Variant in gates:
			if now[e] != shut[e]:
				moved_early[e] = true
	_check(moved_early.is_empty(), "%d gates stay as they are through the setup" % gates.size(), Gates.names(moved_early.keys()))
	var opened := {}
	await _await_gates(game, gates, shut, opened)
	# A map in stages opens the gates of a later stage once that one is played.
	var stages := io.entities.filter(func(e: GSMapEntity) -> bool: return e.classname == "team_control_point_round")
	if stages.size() > 1 and opened.size() < gates.size() and _check(not opened.is_empty(), "the first stage's gates open once it ends"):
		for p: Dictionary in FcControlPoints.points_of(game.map):
			game.map_io.rounds.captured(p["id"], 2, "")
			while game.map_io.rounds.setup_left() > 0.1:
				await hold(game, places, 0.05, true)
			await _await_gates(game, gates, shut, opened)
	var still := gates.filter(func(e: Variant) -> bool: return not opened.has(e))
	_check(still.is_empty(), "%d of %d gates open once %s ends" % [opened.size(), gates.size(), "their setup" if stages.size() > 1 else "it"], Gates.names(still))


## Adds to [param opened] each of [param gates] that leaves its [param shut] state within OPENS_WITHIN seconds.
func _await_gates(game: FcGame, gates: Array, shut: Dictionary, opened: Dictionary) -> void:
	for _k in int(OPENS_WITHIN * 4.0):
		await hold(game, {RED: FAR, BLUE: FAR}, 0.25, true)
		var now := Gates.states(game.map_io.world.io, gates)
		for e: Variant in gates:
			if now[e] != shut[e]:
				opened[e] = true

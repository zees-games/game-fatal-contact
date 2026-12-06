extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMaps := preload("../game/fc_maps.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcModes := preload("../game/fc_modes.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcControlPoints := preload("../game/fc_control_points.gd")

## Every map the picker offers, loaded and started the way a server starts it: the built-in maps and every linked converted
## map (`FcMap.ids() + FcMap.imported_ids()`, the catalogue's own list, so a new map is covered with nothing edited).
## Per map: it builds with spawns; it lists modes, every one a mode this game has; the catalogue row supports each listed mode
## (a control point map that lists `cp` but whose row refuses it was "cannot host Control Point"); a match is set up in the
## first mode it lists, and in `cp` when it lists it, four players join and tick, and each stands alive inside the map's reach.
## A map not linked here is not checked (content is delivered, not in git); the count says how many were.
##
## [codeblock]
## ./game.sh test headless_every_map
## ./game.sh test headless_every_map -- cp-orange-x3     # only the named maps
## [/codeblock]

const PLAYERS := 4
const TICKS := 8
## Then the match runs this long (two seconds at 64 Hz) and everyone must stand on floor inside the map: the sky spawn the
## owner filmed (cp-orange-x3 on 2026-12-04: players floating in an empty sky) is a player with nothing under it.
const SETTLE_TICKS := 128
## Past the map's own bounds plus this, a spawned player is outside the level.
const REACH_SLACK := 8.0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact every offered map")
	var wanted: Array[StringName] = []
	for a in OS.get_cmdline_user_args():
		wanted.append(StringName(a))
	var catalogue := FcMaps.catalogue()
	var ids: Array[StringName] = FcMap.ids() + FcMap.imported_ids()
	var ran := 0
	for id in ids:
		if not wanted.is_empty() and not wanted.has(id):
			continue
		await _one(id, catalogue)
		ran += 1
	_check(ran > 0, "at least one offered map was checked (%d)" % ran)
	_check(wanted.is_empty() or ran == wanted.size(), "every named map is offered (%d of %d)" % [ran, wanted.size()])
	print("offered and linked here: %d" % ids.size())
	_report_sections(ran, ran, ran, ran * 5 + 2)


func _one(id: StringName, catalogue: GSMapCatalogue) -> void:
	var map: FcMap = FcMap.by_id(id)
	_check(map != null and map.spawns.size() > 0, "%s builds with spawns" % id)
	if map == null:
		return
	var def: GSMapDef = catalogue.get_map(id)
	var listed: PackedStringArray = map.modes
	var known := true
	for m in listed:
		known = known and FcModes.by_id(StringName(m)) != null
	_check(known, "%s lists only modes this game has" % id, str(listed))
	var refused := PackedStringArray()
	for m in listed:
		var mode: FcMode = FcModes.by_id(StringName(m))
		# A listed mode the map x mode audit refuses (cp-balloon-race: its balloons sit behind logic switches the converter does not run) is refused on purpose, and headless_map_modes holds that row.
		if mode != null and not map.unplayable_modes.has(m) and not FcMaps.supports_mode(def, mode):
			refused.append(m)
	_check(def != null and refused.is_empty(), "%s's catalogue row supports each mode it lists" % id, str(refused))
	var plays := PackedStringArray()
	# Imported maps list their modes; a built-in lists none and hosts what it is built for, so free-for-all stands in.
	for m in (listed if not listed.is_empty() else PackedStringArray(["ffa"])):
		if ["ffa", "tdm", "cp", "ctf", "gungame"].has(m) and not plays.has(m):
			plays.append(m)
	if plays.has("ffa") and plays.has("gungame"):
		plays.remove_at(plays.find("gungame"))
	var failed := PackedStringArray()
	for m in plays:
		var why := await _play(map, m)
		if why != "":
			failed.append("%s: %s" % [m, why])
	_check(failed.is_empty(), "%s starts a match and spawns four players (%s)" % [id, ",".join(plays)], "; ".join(failed))
	if listed.has("cp"):
		var points := FcControlPoints.points_of(map)
		_check(points.size() >= 2, "%s lists cp and has at least two control points" % id, str(points.size()))
	else:
		_check(true, "%s lists no control point mode" % id)


## "" when four players spawned alive and in reach in mode [param mode_id], else what went wrong.
func _play(map: FcMap, mode_id: String) -> String:
	var game := FcGame.new()
	game.tick_rate = 64
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	match mode_id:
		"cp":
			game.mode = FcMode.control_point()
		"tdm":
			game.mode = FcMode.team_deathmatch()
		"ctf":
			game.mode = FcMode.capture_the_flag()
		"gungame":
			game.mode = FcMode.gun_game_mode()
		_:
			game.mode = FcMode.free_for_all(25)
	add_child(game)
	var why := ""
	var set_up := game.setup(map)
	if not set_up.ok:
		why = "setup refused: %s" % set_up.error.message
	else:
		game.match_node.rules.warmup_sec = 0.0
		game.match_node.rules.countdown_sec = 0.0
		for b in PLAYERS:
			var _a := game.add_player(b + 1, "P%d" % b)
		game.start(0)
		for _t in TICKS:
			game.tick({})
		var started: Array[Vector3] = []
		for b in PLAYERS:
			started.append(game.player_for(b + 1).controller.state.position if game.player_for(b + 1) != null else Vector3.ZERO)
		var landed: Array[bool] = [false, false, false, false]
		for _t in SETTLE_TICKS:
			game.tick({})
			for b in PLAYERS:
				var p := game.player_for(b + 1)
				if p != null and p.controller.state.is_grounded():
					landed[b] = true
		var reach := map.extent + REACH_SLACK
		# A surf map is slid down in the air by design: it counts as standing while the player stays inside the map.
		var surfing := map.movement_profile == &"surf"
		for b in PLAYERS:
			var player := game.player_for(b + 1)
			if player == null:
				why = "player %d never joined" % (b + 1)
				break
			var at: Vector3 = player.controller.state.position
			if not is_finite(at.x + at.y + at.z) or absf(at.x) > reach or absf(at.z) > reach:
				why = "player %d spawned at %s, outside reach %.0f" % [b + 1, at, reach]
				break
			# Stood on floor at some point in two seconds, or is in swim or ladder mode (a custom mode: pacific-b1 and the surf islands have water): a spawn over nothing never lands.
			if absf(at.y) > reach or not (landed[b] or surfing or player.controller.state.mode >= GSFpsState.FIRST_CUSTOM_MODE):
				why = "player %d at %s is not standing on floor after %d ticks (a sky spawn; spawned at %s, mode %d)" % [b + 1, at, SETTLE_TICKS, started[b], player.controller.state.mode]
				break
		if why == "" and mode_id == "cp" and (game.objectives == null or game.objectives.layout != &"cp"):
			why = "no control point layout was built"
	game.free()
	await get_tree().process_frame
	return why

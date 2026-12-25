extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcRosterTurn := preload("../game/fc_roster_turn.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

## `sv_native_turn_roster`: gs-sim's `GSSimRosterTurn` finishes the same match as FcGame's `_finish_batched_player`, bit for bit every
## tick, on a map whose volumes move, hurt and carry players (`places`; an older gs-sim runs their heads in script: `take_headed`) and on one with few, where the
## whole-tick span may finish every turn before this lane is asked (0 and 0 in the printout: only the digests say anything there).

const TICK_RATE := 66
const BOTS := 14
const SECONDS := 5.0
const MAPS: Array[StringName] = [&"surf_japan_ptad", &"cp-orange-x3"]

const SECTIONS := 2
const CHECKS_PER_MAP := 5
const CHECKS := SECTIONS * CHECKS_PER_MAP

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: turns finished in gs-sim play the script's match to the bit")
	var was := FcRosterTurn.enabled
	for map in MAPS:
		_entered += 1
		if FcImportedMaps.has(map) and GSSim.has(&"roster_turn"):
			await _map(map)
		else:
			for _i in CHECKS_PER_MAP:
				_check(true, "%s: absent here, or gs-sim lacks GSSimRosterTurn: not played" % map)
		_completed += 1
	FcRosterTurn.enabled = was
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _map(map: StringName) -> void:
	var def: Variant = FcMap.by_id(map)
	FcRosterTurn.enabled = false
	var script := await _play(def)
	FcRosterTurn.enabled = true
	var native := await _play(def)
	var first := -1
	for i in mini(script[0].size(), native[0].size()):
		if script[0][i] != native[0][i]:
			first = i
			break
	_check(script[0].size() == int(SECONDS * TICK_RATE) and script[1] == 0, "%s: the script played the match alone (%d ticks, %d turns in gs-sim)" % [map, script[0].size(), script[1]])
	_check(first == -1 and native[0].size() == script[0].size(), "%s: every tick's players are the script's" % map, "first differing tick %d" % first)
	var asked: bool = map == &"surf_japan_ptad" or native[2] > 0
	_check(native[1] > 0 or not asked, "%s: gs-sim finished turns (%d, the script %d; why: %s)" % [map, native[1], native[2], native[4]])
	var near: bool = FcRosterTurn.heads_ready() and map == &"surf_japan_ptad"
	var few: bool = native[3] * 4 < native[1] if FcRosterTurn.places_ready() else native[3] > 0
	_check(few or not near, "%s: gs-sim moved the players near a volume, or an older one had them run their own head first (%d)" % [map, native[3]])
	# Half the match's rows rest: without API 93 they would all be the script's.
	var rests: bool = FcRosterTurn.rests_ready() and map == &"surf_japan_ptad"
	_check(native[1] > native[2] or not rests, "%s: gs-sim finished most turns with bodies sitting ticks out (%d, the script %d)" % [map, native[1], native[2]])


## One match: [per-tick digests, turns finished in gs-sim, turns handed back, turns whose head was the player's own, why].
func _play(def: Variant) -> Array:
	var game := FcGame.new()
	game.name = "Arena_turn_%d" % int(FcRosterTurn.enabled)
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var _setup := game.setup(def)
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	var players: Array[FcPlayer] = []
	var minds: Array[FcBots.Mind] = []
	for i in BOTS:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			minds.append(mind)
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	var taken0 := FcRosterTurn.taken
	var refused0 := FcRosterTurn.refused
	var headed0 := FcRosterTurn.headed
	var digests := PackedStringArray()
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			commands[players[i].player_id] = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
			players[i].body_every = 1 + (i % 4)
		game.tick(commands)
		var row := PackedFloat64Array()
		for p in players:
			var s: GSFpsState = p.controller.state if p.controller != null else null
			if s == null:
				continue
			row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch,
				s.tick, s.mode, s.crouch_fraction, p._fit_k, float(p._post_moved), float(p.health.alive), p.health.health,
				p._muzzle.x, p._muzzle.y, p._muzzle.z, p._command.slot, p._command.buttons, p._command.yaw, p._command.pitch, float(p.aiming)])
		digests.append(row.to_byte_array().hex_encode().md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var out := [digests, FcRosterTurn.taken - taken0, FcRosterTurn.refused - refused0, FcRosterTurn.headed - headed0, ", ".join(FcRosterTurn.refusals())]
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out

extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcRosterTurn := preload("../game/fc_roster_turn.gd")
const FcWalkHeld := preload("../game/fc_walk_held.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

## `sv_native_turn_roster`: gs-sim's `GSSimRosterTurn` finishes the same match as FcGame's `_finish_batched_player`, bit for bit every
## tick, on a map whose volumes move, hurt and carry players (`places`; an older gs-sim runs their heads in script: `take_headed`) and on one with few, where the
## whole-tick span may finish every turn before this lane is asked (0 and 0 in the printout: only the digests say anything there).
## Then the same with players whose motors the batch leaves to script (`HELD`), as a client's: they hold the batch up, and
## `sv_native_walk_held` asks the passes for the players behind them once their turns are over.

const TICK_RATE := 66
const BOTS := 14
const SECONDS := 5.0
const MAPS: Array[StringName] = [&"surf_japan_ptad", &"cp-orange-x3"]
## Maps with ladders and water the players are put on every [constant DROP_TICKS] ticks (`modes`, API 105).
const WET_MAPS: Array[StringName] = [&"crackhouse", &"surf_japan_ptad"]
const DROP_TICKS := 45

## The players whose motors run in script in each held match: the first, two later ones, the first two and the last.
const HELD: Array[PackedInt32Array] = [[0], [2, 5], [0, 1, 13]]

const CHECKS_PER_MAP := 5
const CHECKS_HELD := 2 * 3
const CHECKS_WET := 3
const SECTIONS := 4 + 2
const CHECKS := 2 * (CHECKS_PER_MAP + CHECKS_HELD + CHECKS_WET)

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: turns finished in gs-sim play the script's match to the bit")
	var was := FcRosterTurn.enabled
	var held_was := FcWalkHeld.enabled
	FcWalkHeld.enabled = true
	for map in MAPS:
		_entered += 1
		if FcImportedMaps.has(map) and GSSim.has(&"roster_turn"):
			await _map(map)
		else:
			for _i in CHECKS_PER_MAP:
				_check(true, "%s: absent here, or gs-sim lacks GSSimRosterTurn: not played" % map)
		_completed += 1
		_entered += 1
		if FcImportedMaps.has(map) and GSSim.has(&"roster_turn") and FcWalkHeld.ready():
			await _held(map)
		else:
			for _i in CHECKS_HELD:
				_check(true, "%s: absent here, or gs-sim lacks GSSimRosterTurn: not played held" % map)
		_completed += 1
	for map in WET_MAPS:
		_entered += 1
		if FcImportedMaps.has(map) and FcRosterTurn.modes_ready():
			await _wet(map)
		else:
			for _i in CHECKS_WET:
				_check(true, "%s: absent here, or gs-sim lacks GSSimRosterTurn.modes: not climbed" % map)
		_completed += 1
	FcRosterTurn.enabled = was
	FcWalkHeld.enabled = held_was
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


func _wet(map: StringName) -> void:
	var def: Variant = FcMap.by_id(map)
	FcRosterTurn.enabled = false
	var script := await _play(def, [], true)
	FcRosterTurn.enabled = true
	var native := await _play(def, [], true)
	var first := -1
	for i in mini(script[0].size(), native[0].size()):
		if script[0][i] != native[0][i]:
			first = i
			break
	_check(first == -1 and native[0].size() == script[0].size(), "%s climbed and swum: every tick's players are the script's" % map, "first differing tick %d" % first)
	_check(script[6] > 0, "%s: players climbed or swam (%d player ticks)" % [map, script[6]])
	# A player's own script runs his volumes only when the motor's row is not his: the tick he was put there, and his first one off a ladder or
	# out of water, whose row still has that mode's tunables.
	var wet := 0
	for why: String in native[4].split(", ", false):
		if why.contains("ladder") or why.contains("water"):
			wet += int(why.get_slice(" ", why.get_slice_count(" ") - 1))
	var most := 2 * BOTS * ceili(SECONDS * TICK_RATE / DROP_TICKS)
	_check(native[1] > 0 and native[2] == 0 and wet <= most, "%s: gs-sim took every turn at a ladder or water (%d taken, the script %d), the volumes of %d by script (most %d; why: %s)" % [
			map, native[1], native[2], wet, most, native[4]])


func _held(map: StringName) -> void:
	var def: Variant = FcMap.by_id(map)
	var least := FcWalkHeld.least
	# A roster this small would ask once a tick only.
	FcWalkHeld.least = 1
	for held in HELD:
		FcRosterTurn.enabled = false
		FcWalkHeld.enabled = false
		var script := await _play(def, held)
		FcRosterTurn.enabled = true
		FcWalkHeld.enabled = true
		var asks := FcWalkHeld.asks
		var native := await _play(def, held)
		asks = FcWalkHeld.asks - asks
		print("  %s held %s: passes asked again %d times, %d turns in gs-sim, the script %d, one at a time %d" % [map, held, asks, native[1], native[2], native[5]])
		_check(script[0] == native[0], "%s held %s: every tick's players are the script's" % [map, held])
		_check(asks > 0, "%s held %s: the passes were asked after a held turn (%d times)" % [map, held, asks])
	FcWalkHeld.least = least


## One match: [per-tick digests, turns finished in gs-sim, turns handed back, turns whose head was the player's own, why, turns taken one at a time].
## [param held]: the players who are clients with a view lag, whose motors the batch leaves to script.
## [param drops]: the players are put on the map's ladders and in its water in turn; the seventh answer is their ticks there.
func _play(def: Variant, held: PackedInt32Array = [], drops: bool = false) -> Array:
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
	if not held.is_empty():
		# As FcNetBridge does for a client with a view lag: his hulls are asked of the game, so the batch leaves his motor to script.
		game.remote_lags_fn = func(mover_id: int) -> bool: return held.has(mover_id - 100)
		game.remote_feet_fn = func(_other_id: int, _mover_id: int, _tick: int) -> Variant: return null
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	var taken0 := FcRosterTurn.taken
	var refused0 := FcRosterTurn.refused
	var headed0 := FcRosterTurn.headed
	var ran0 := FcRosterTurn.ran
	var digests := PackedStringArray()
	var boxes: Array[AABB] = []
	if drops:
		boxes.append_array(game.map.mechanics.ladders)
		boxes.append_array(game.map.mechanics.water)
	var off_foot := 0
	for tick_index in int(SECONDS * TICK_RATE):
		if not boxes.is_empty() and tick_index % DROP_TICKS == 0:
			for i in players.size():
				var at: AABB = boxes[(i + tick_index / DROP_TICKS * players.size()) % boxes.size()]
				players[i].controller.state.position = at.get_center() - Vector3.UP * minf(at.size.y * 0.25, 0.5)
				players[i].controller.state.velocity = Vector3.DOWN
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
			off_foot += int(s.mode == p.ladder.mode_id or s.mode == p.swim.mode_id)
			row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch,
				s.tick, s.mode, s.crouch_fraction, p._fit_k, float(p._post_moved), float(p.health.alive), p.health.health,
				p._muzzle.x, p._muzzle.y, p._muzzle.z, p._command.slot, p._command.buttons, p._command.yaw, p._command.pitch, float(p.aiming)])
		digests.append(row.to_byte_array().hex_encode().md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var out := [digests, FcRosterTurn.taken - taken0, FcRosterTurn.refused - refused0, FcRosterTurn.headed - headed0, ", ".join(FcRosterTurn.refusals()),
		FcRosterTurn.taken - taken0 - (FcRosterTurn.ran - ran0), off_foot]
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out

extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcNativeTick := preload("../game/fc_native_tick.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcRustTick := preload("../game/fc_rust_tick.gd")
const FcRosterTurn := preload("../game/fc_roster_turn.gd")
const FcRosterLeave := preload("../game/fc_roster_leave.gd")
const FcSettledPass := preload("../game/fc_settled_pass.gd")
const FcSpreadPass := preload("../game/fc_spread_pass.gd")
const FcWalkRows := preload("../game/fc_walk_rows.gd")

## `fc_post_outcome_fast`: the tick flush's fast post of an empty weapon outcome (no shots, no spawns, player unprotected)
## plays the same match as the full post, bit for bit every tick, in both batched lanes: states, health, spawn protection
## and the shots resolved. With the cvar on both paths must have run (bots fire and idle), with it off only the full one.

const TICK_RATE := 66
const BOTS := 14
const SECONDS := 4.0
const MAP := &"cp-orange-x3"

const SECTIONS := 2
const CHECKS := 14

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the fast post of an empty weapon outcome plays the full post's match to the bit")
	var def: Variant = FcMap.by_id(MAP) if FcImportedMaps.has(MAP) else null
	if def == null:
		print("absent here: %s; the built-in box map plays instead" % MAP)
		def = FcMap.dm_box()
	var players_was := FcNativeTick.players
	for lane_players in [true, false]:
		_entered += 1
		FcNativeTick.players = lane_players
		await _lane(def, "call lane" if lane_players else "pass lane")
		_completed += 1
	FcNativeTick.players = players_was
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _lane(def: Variant, lane: String) -> void:
	var was := FcPlayer.post_outcome_fast
	var lean_was := FcPlayer.post_rows_lean
	FcPlayer.post_rows_lean = true
	FcPlayer.post_outcome_fast = false
	# These passes finish an idle player's turn with the fast post built in, whatever the cvar says: the reference match goes without them.
	var passes: Array[GDScript] = [FcRustTick, FcRosterTurn, FcRosterLeave, FcSettledPass, FcSpreadPass, FcWalkRows]
	var passes_was := passes.map(func(s: GDScript) -> bool: return s.get(&"enabled"))
	for s in passes:
		s.set(&"enabled", false)
	var full := await _play(def)
	for i in passes.size():
		passes[i].set(&"enabled", passes_was[i])
	FcPlayer.post_outcome_fast = true
	var fast := await _play(def)
	FcPlayer.post_rows_lean = false
	var plain := await _play(def)
	FcPlayer.post_outcome_fast = was
	FcPlayer.post_rows_lean = lean_was
	_check(plain[0] == fast[0], "%s: fc_post_rows_lean plays the same match to the bit as rows appended and posted one by one" % lane,
		"first differing tick %d" % _first_diff(plain[0], fast[0]))
	_check(plain[1] == fast[1] and plain[2] == fast[2] and plain[3] == fast[3],
		"%s: the lean flush posts as many fast and full outcomes and shots (%d/%d/%d vs %d/%d/%d)" % [lane, fast[1], fast[2], fast[3], plain[1], plain[2], plain[3]])
	_check(full[0].size() == int(SECONDS * TICK_RATE), "%s: the match was played (%d ticks)" % [lane, full[0].size()])
	var first := -1
	for i in mini(full[0].size(), fast[0].size()):
		if full[0][i] != fast[0][i]:
			first = i
			break
	_check(first == -1 and fast[0].size() == full[0].size(), "%s: every tick's states, health, protection and shots are the full post's" % lane,
		"first differing tick %d" % first)
	_check(full[1] == 0 and full[2] > 0, "%s: with the cvar off every outcome took the full post (%d fast, %d full)" % [lane, full[1], full[2]])
	_check(fast[1] > 0, "%s: with the cvar on empty outcomes took the fast post (%d)" % [lane, fast[1]])
	_check(fast[2] > 0 and fast[3] > 0 and fast[3] == full[3], "%s: outcomes with shots or protection still took the full post (%d full, %d shots, %d with the cvar off)" % [lane, fast[2], fast[3], full[3]])


## `fc_post_rows_lean` (row arrays kept across ticks, the idle posts in the flush's loop) plays the same match as without.
func _first_diff(a: PackedStringArray, b: PackedStringArray) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())


## One match: [per-tick digests, fast posts, full posts, shots resolved].
func _play(def: Variant) -> Array:
	var game := FcGame.new()
	game.name = "Arena_post_%d" % (1 if FcPlayer.post_outcome_fast else 0)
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
	var players: Array = []
	var minds: Array = []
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
	var fast0: int = game.post_outcome_fast_count
	var full0: int = game.post_outcome_full_count
	var shots0: int = game.post_outcome_shots
	var digests := PackedStringArray()
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			commands[players[i].player_id] = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
		game.tick(commands)
		var row := PackedFloat64Array()
		for p: FcPlayer in players:
			var s: GSFpsState = p.controller.state if p.controller != null else null
			if s == null:
				continue
			row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch,
				s.tick, s.mode, p.health.health, p.health.armour, 1.0 if p.health.alive else 0.0, p.health.invulnerable_until_tick,
				1.0 if p.protected_view else 0.0, 1.0 if game._protect_anchor.has(p.player_id) else 0.0])
		digests.append(row.to_byte_array().hex_encode().md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var out := [digests, game.post_outcome_fast_count - fast0, game.post_outcome_full_count - full0, game.post_outcome_shots - shots0]
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out

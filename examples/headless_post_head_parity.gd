extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerBody := preload("../game/fc_player_sim.gd")
const FcPostHeadPass := preload("../game/fc_post_head_pass.gd")
const FcNativeTick := preload("../game/fc_native_tick.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcRustTick := preload("../game/fc_rust_tick.gd")
const FcRosterTurn := preload("../game/fc_roster_turn.gd")
const FcRosterLeave := preload("../game/fc_roster_leave.gd")
const FcSettledPass := preload("../game/fc_settled_pass.gd")
const FcSpreadPass := preload("../game/fc_spread_pass.gd")
const FcWalkRows := preload("../game/fc_walk_rows.gd")

## `sv_native_post_head`: gs-sim's `GSSimServerTick.post_head` (volume skip, hitbox height scale, end feet) plays the same match as
## `FcPlayerBody.tick_post_head`'s script path, bit for bit every tick, in both batched lanes; a verify play counts rows whose skip or scale disagree,
## on the converted map and on dm_box (a built-in map: every player is clear, FcVolumePrefilter).

const TICK_RATE := 66
const BOTS := 14
const SECONDS := 4.0
const MAP := &"cp-orange-x3"

## Two maps (the converted one, then dm_box) in two lanes each.
const SECTIONS := 4
const CHECKS_PER_LANE := 7
const CHECKS := SECTIONS * CHECKS_PER_LANE

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the players' post-head in gs-sim plays the script's match to the bit")
	var native := ClassDB.class_exists(&"GSSimServerTick") and ClassDB.class_has_method(&"GSSimServerTick", &"post_head")
	if not native:
		print("gs-sim has no GSSimServerTick.post_head: only the script lane is exercised")
	# The converted map has volumes to skip; the built-in box map has none, so every row its players fill is a skip.
	var imported: Variant = FcMap.by_id(MAP) if FcImportedMaps.has(MAP) else null
	if imported == null:
		print("absent here: %s; only the built-in box map is played" % MAP)
	var players_was := FcNativeTick.players
	for entry: Array in [[imported, String(MAP)], [FcMap.dm_box(), "dm_box"]]:
		for lane_players in [true, false]:
			_entered += 1
			FcNativeTick.players = lane_players
			var lane := "%s %s" % [entry[1], "call lane" if lane_players else "pass lane"]
			if entry[0] == null:
				for _i in CHECKS_PER_LANE:
					_check(true, "%s: no converted map: not played" % lane)
			else:
				await _lane(entry[0], native, lane, entry[1] != "dm_box")
			_completed += 1
	FcNativeTick.players = players_was
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _lane(def: Variant, native: bool, lane: String, imported: bool) -> void:
	var was := FcPostHeadPass.enabled
	FcPostHeadPass.enabled = false
	var script := await _play(def)
	FcPostHeadPass.enabled = true
	# These passes take most turns whole, post head included, before this one is asked: the two matches that count its rows go without them.
	var passes: Array[GDScript] = [FcRustTick, FcRosterTurn, FcRosterLeave, FcSettledPass, FcSpreadPass, FcWalkRows]
	var passes_was := passes.map(func(s: GDScript) -> bool: return s.get(&"enabled"))
	for s in passes:
		s.set(&"enabled", false)
	FcPlayerBody.head_verify = true
	var verify := await _play(def)
	FcPlayerBody.head_verify = false
	var fast := await _play(def)
	for i in passes.size():
		passes[i].set(&"enabled", passes_was[i])
	FcPostHeadPass.enabled = was
	_check(script[0].size() == int(SECONDS * TICK_RATE), "%s: the match was played (%d ticks)" % [lane, script[0].size()])
	var first := -1
	for i in mini(script[0].size(), fast[0].size()):
		if script[0][i] != fast[0][i]:
			first = i
			break
	_check(first == -1 and fast[0].size() == script[0].size(), "%s: every tick's states and hitboxes are the script's" % lane,
		"first differing tick %d" % first)
	_check(script[1] == 0 and script[4].x == 0, "%s: with the cvar off no row was answered (%d fast, %d rows)" % [lane, script[1], script[4].x])
	if native:
		_check(verify[2] > 0 and verify[3] == 0, "%s: verified rows agree with the script (%d checked, %d differ)" % [lane, verify[2], verify[3]])
		_check(fast[1] > 0, "%s: players took the gs-sim path (%d player ticks)" % [lane, fast[1]])
		_check(fast[4].x > 0, "%s: gs-sim answered rows (%d, %d slot misses)" % [lane, fast[4].x, fast[4].y])
		# The call lane (sv_native_players, the default) leaves a sat-out body's row unrun; the pass lane need not.
		_check(fast[5] > 0 or not imported or not lane.ends_with("call lane"), "%s: rows with no slot run took the script rows (%d player ticks, %d slot misses)" % [lane, fast[5], fast[4].y])
	else:
		_check(true, "%s: no library: the verify play is not checked" % lane)
		_check(true, "%s: no library: the fast path is not checked" % lane)
		_check(true, "%s: no library: the gs-sim rows are not checked" % lane)
		_check(true, "%s: no library: the script rows are not checked" % lane)


## One match: [per-tick digests, fast player ticks, verified rows, differing rows, gs-sim (rows, misses), script rows].
func _play(def: Variant) -> Array:
	var game := FcGame.new()
	game.name = "Arena_head_%d" % (1 if FcPostHeadPass.enabled else 0)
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
	var fast0 := FcPlayerBody.head_fast
	var checked0 := FcPlayerBody.head_checked
	var misses0 := FcPlayerBody.head_misses
	var script0 := FcPlayerBody.head_script
	var counts0 := FcPostHeadPass.counters(game._native_tick.native if game._native_tick_on else null)
	var digests := PackedStringArray()
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			commands[players[i].player_id] = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
			# Far-bot body periods, so some bodies sit ticks out and their rows reach the script rows (fc_post_head_script_rows).
			players[i].body_every = 1 + (i % 4)
		game.tick(commands)
		var row := PackedFloat64Array()
		for p: FcPlayer in players:
			var s: GSFpsState = p.controller.state if p.controller != null else null
			if s == null:
				continue
			row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch,
				s.tick, s.mode, s.crouch_fraction, p._fit_k, 1.0 if p._post_moved else 0.0, 1.0 if p.health.alive else 0.0])
		digests.append(row.to_byte_array().hex_encode().md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var counts := FcPostHeadPass.counters(game._native_tick.native if game._native_tick_on else null) - counts0
	var out := [digests, FcPlayerBody.head_fast - fast0, FcPlayerBody.head_checked - checked0,
		FcPlayerBody.head_misses - misses0, counts, FcPlayerBody.head_script - script0]
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out


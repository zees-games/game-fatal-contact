extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerBody := preload("../game/fc_player_body.gd")
const FcPlayerPass := preload("../game/fc_player_pass.gd")
const FcNativeTick := preload("../game/fc_native_tick.gd")

## `sv_native_player_pass`: the batched players' loop's pre-motor pass (body gate and ladder wish) through gs-sim's
## `GSSimServerTick.pre` plays the same match as the script's `tick_pre` and `body_delta` per player: every player's
## state, body gate and ladder wish equal to the bit every tick, with bots on every body rate (near and far tiers, so
## ticks are both run and sat out). Without the library only the script lane runs, and the suite says so.
## The first section plays with `sv_native_players` off (the per-player loop's pass); the second with it on, where the
## one gs-player-controller call takes every row from the same pass through its `tick_filled` (API 60) instead of a
## script hook per row: the pass off and on again equal to the bit, and the call path seen taking the filled rows.

const TICK_RATE := 66
const BOTS := 16
const SECONDS := 6.0

const SECTIONS := 2
const CHECKS := 13

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the players' pre-motor pass in gs-sim plays the script's match to the bit")
	var native := ClassDB.class_exists(&"GSSimServerTick") and ClassDB.class_has_method(&"GSSimServerTick", &"pre")
	if not native:
		print("gs-sim has no GSSimServerTick.pre: only the script lane is exercised")
	await _section(native, false)
	await _section(native, true)
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## One section: the match with the pass off, then on, with `sv_native_players` at [param call_path].
func _section(native: bool, call_path: bool) -> void:
	print("-- sv_native_players %s" % ("on: the one gs-player-controller call" if call_path else "off: the per-player loop"))
	_entered += 1
	var was := FcPlayerPass.enabled
	var players_was := FcNativeTick.players
	FcNativeTick.players = call_path
	FcPlayerPass.enabled = false
	var filled_from := FcPlayerPass.filled_calls
	var script := await _play()
	var filled_off := FcPlayerPass.filled_calls - filled_from
	FcPlayerPass.enabled = true
	var lane := script
	filled_from = FcPlayerPass.filled_calls
	if native:
		lane = await _play()
	var filled_on := FcPlayerPass.filled_calls - filled_from
	FcPlayerPass.enabled = was
	FcNativeTick.players = players_was
	_check(script[0].size() == int(SECONDS * TICK_RATE), "the match was played (%d ticks)" % script[0].size())
	_check(script[1] > 0 and script[2] > 0, "bodies both ran and sat ticks out (%d run, %d skipped)" % [script[1], script[2]])
	var first := -1
	for i in mini(script[0].size(), lane[0].size()):
		if script[0][i] != lane[0][i]:
			first = i
			break
	_check(first == -1 and lane[0].size() == script[0].size(), "every tick's states, gates and wishes are the script's to the bit",
		"first differing tick %d" % first)
	_check(lane[2] == script[2], "as many ticks sat out (%d / %d)" % [lane[2], script[2]])
	if native:
		_check(lane[3].x > 0 and lane[3].y == script[2], "gs-sim answered the rows (%d) and skipped what the script did (%d)" % [lane[3].x, lane[3].y])
		_check(script[3].x == 0, "with the cvar off gs-sim answered none (%d)" % script[3].x)
	else:
		_check(true, "no library: the gs-sim rows are not checked")
		_check(true, "no library: the off lane is the only lane")
	if call_path:
		_check(filled_off == 0 and (filled_on > 0 or not native),
			"the call took its rows from the pass only with it on (%d ticks off, %d on)" % [filled_off, filled_on])
	_completed += 1


## One match: [per-tick digests, run ticks, sat-out ticks, gs-sim (rows, skips)].
func _play() -> Array:
	var game := FcGame.new()
	game.name = "Arena_pass_%d" % (1 if FcPlayerPass.enabled else 0)
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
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
	var skipped0 := FcPlayerBody.body_skipped
	var digests := PackedStringArray()
	var ran := 0
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			commands[players[i].player_id] = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
		# A body rate per bot (as the far tiers set it), so the gate both runs and sits ticks out.
		for i in players.size():
			players[i].body_every = 1 + (i % 4)
		game.tick(commands)
		var row := PackedFloat64Array()
		for p: FcPlayer in players:
			var s: GSFpsState = p.controller.state if p.controller != null else null
			if s == null:
				continue
			row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch,
				s.tick, s.mode, p.body_last_tick, p.body_d, p.ladder.wish.x, p.ladder.wish.z, p.ladder.now, 1.0 if p.health.alive else 0.0])
			ran += 1 if p.body_last_tick == tick else 0
		digests.append(row.to_byte_array().hex_encode().md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var counts: Vector2i = game._player_pass.counters()
	var skipped := FcPlayerBody.body_skipped - skipped0
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return [digests, ran, skipped, counts]

extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcBotThreads := preload("../game/fc_bot_threads.gd")
const Tables := preload("botthreads_tables.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcBotsWorldNav := preload("../game/fc_bots_world_nav.gd")

## `bot_threads`: 24 bots on dm_box play a deathmatch one bot at a time (threads 0, twice), then all bots at once in gs-sim
## with 1, 4 and 8 threads; every bot's position, view and commands, hashed every few ticks, are identical in all of them.

const TICK_RATE := 33
const BOTS := 24
const SECONDS := 20.0
const THREADS := [0, 0, 1, 4, 8]
## Every check below, by hand; a section that stops early is a failure, not a pass.
const SECTIONS := 5
const CHECKS := 18

## An imported map, whose sight is the physics space's (dm_box's is analytic) and whose routes come from a baked mesh.
const IMPORTED_MAP := &"dm-morpheus"
const IMPORTED_BOTS := 16
const IMPORTED_SECONDS := 10.0

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: bot_threads plays the same match")
	# 24 bots and no person would coast on think tiers, leaving fewer thinkers a tick than the pool starts for.
	FcBots.tiers.above = -1
	# The imported map's edge join whole in one frame: a 6 ms slice ends on the wall clock, and on a loaded box where it
	# paused changed a bot's ground normal on dm-morpheus later in the match (fc-headless-1), at any thread count.
	FcBotsWorldNav.NavWorld.join_slice_usec = 0
	_section("the same match at every thread count")
	var digests: Array[PackedStringArray] = []
	var kills: Array[int] = []
	var parallel: Array[int] = []
	for count: int in THREADS:
		var played := await _play(count)
		digests.append(played[0])
		kills.append(played[1])
		parallel.append(played[2])
	_check(digests[0].size() > 10 and kills[0] >= 0, "the match was played (%d digests, %d kills)" % [digests[0].size(), kills[0]])
	_check(digests[0] == digests[1], "two runs on one thread are identical (the match is deterministic)")
	for i in range(2, THREADS.size()):
		_check(digests[i] == digests[0], "bot_threads %d plays the match thread 0 plays (%d kills)" % [THREADS[i], kills[i]])
	_check(parallel[2] > 100 and parallel[3] > 100 and parallel[4] > 100, "the crowd really thought in one call (%d, %d, %d ticks)" % [parallel[2], parallel[3], parallel[4]])
	_check(parallel[0] == 0, "and bot_threads 0 never did")
	_done()

	_section("the brain profile (--brain-us) times brains on bot threads")
	await _brain_phases_threaded(digests[0])
	_done()

	_section("an imported map, sight through the physics space")
	await _imported_map()
	_done()

	_section("under the minimum, or off, nothing changes")
	FcBotThreads.threads = 4
	_check(not FcBotThreads.active(FcBotThreads.MIN_BOTS - 1), "fewer bots than the minimum think on the main thread")
	_check(FcBotThreads.active(FcBotThreads.MIN_BOTS), "the minimum goes parallel")
	FcBotThreads.threads = 0
	_check(not FcBotThreads.active(64), "bot_threads 0 is off at any count")
	_done()

	_section("coasting bots play the same match twice")
	await _tiers()
	_done()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## [constant IMPORTED_MAP] played at threads 0 twice, 4 and 1: the same digests, through the parallel path.
func _imported_map() -> void:
	if FcMap.by_id(IMPORTED_MAP) == null:
		print("skip %s: not linked" % IMPORTED_MAP)
		for i in 3:
			_check(true, "(skipped: no imported map linked)")
	else:
		var off := await _play(0, IMPORTED_MAP)
		var off_again := await _play(0, IMPORTED_MAP)
		var on := await _play(4, IMPORTED_MAP)
		var one := await _play(1, IMPORTED_MAP)
		var first_diff := Tables.first_window(off[0], on[0])
		var first_off_diff := Tables.first_window(off[0], off_again[0])
		print("imported: first differing window: off vs off-again %d, off vs on %d, off vs threads 1 %d (of %d)" % [first_off_diff, first_diff, Tables.first_window(off[0], one[0]), off[0].size()])
		if first_off_diff >= 0 or first_diff >= 0:
			print("imported: off vs off-again %s" % Tables.first_entry_diff(off[3], off_again[3]))
			print("imported: off vs on %s" % Tables.first_entry_diff(off[3], on[3]))
		_check(off[0] == off_again[0], "two runs on one thread are identical on %s too" % IMPORTED_MAP)
		_check(off[0] == on[0] and off[0].size() > 5, "bot_threads 4 plays the %s match thread 0 plays (%d, %d kills)" % [IMPORTED_MAP, off[1], on[1]])
		_check(on[2] > 50 and off[2] == 0, "through the parallel path (%d ticks)" % on[2])


func _section(title: String) -> void:
	_entered += 1
	print("")
	print("-- %s" % title)


func _done() -> void:
	_completed += 1


## Waits until [param world]'s routes are baked and its navigation map synced (an imported map).
func _routes_warm(world: FcBots.World) -> void:
	# The routes start when the mesh bake lands; start every run from there.
	var _first := world.route(Vector3.ZERO, Vector3.ONE)
	var frames := 0
	while world.is_route_pending() and frames < 3000:
		await get_tree().process_frame
		frames += 1
	# The navigation map syncs frames after the bake; starting before warm() puts the routes on a load-dependent tick.
	while not world.warm() and frames < 3000:
		await get_tree().process_frame
		frames += 1


## Every one of [param players]' commands this tick, by player id, each also written onto [param window] with where it stands.
static func _think(game: FcGame, players: Array[FcPlayer], minds: Array[FcBots.Mind], tick: int, window: PackedStringArray) -> Dictionary:
	var made: Array = []
	if FcBotThreads.active(players.size()):
		made = FcBotThreads.think_all(game, players, minds, tick, float(TICK_RATE))
	else:
		for i in players.size():
			made.append(FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE)))
	var commands := {}
	for i in players.size():
		var move: GSFpsCommand = made[i][0]
		var fire: GSWeaponCommand = made[i][1]
		commands[players[i].player_id] = made[i]
		window.append("%d:%.4f,%.4f,%d,%d" % [i, move.yaw, move.pitch, move.buttons, fire.buttons])
		var state: GSFpsState = players[i].controller.state if players[i].controller != null else null
		if state != null:
			window.append("%.4f,%.4f,%.4f" % [state.position.x, state.position.y, state.position.z])
	return commands


## One match with [param count] threads: [digests, kills, ticks the whole-crowd path ran, the raw windows behind the digests].
func _play(count: int, map_id: StringName = &"") -> Array:
	FcBotThreads.threads = count
	FcBotThreads.par_ticks = 0
	var game := FcGame.new()
	game.name = "Arena_%d" % count
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	# Own space, unstepped while routes warm: each step rebalances the broadphase cast_motion answers in (fc-headless-1).
	var top: Node = game if map_id == &"" else SubViewport.new()
	if top != game:
		(top as SubViewport).own_world_3d = true
		top.add_child(game)
		PhysicsServer3D.set_active(false)
	add_child(top)
	var _setup := game.setup(FcMap.dm_box() if map_id == &"" else FcMap.by_id(map_id))
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.match_node.rules.respawn_delay_sec = 1.0
	var kills := [0]
	game.player_killed.connect(func(_entry: GSKillFeed.Entry) -> void: kills[0] += 1)
	var players: Array[FcPlayer] = []
	var minds: Array[FcBots.Mind] = []
	var bots := BOTS if map_id == &"" else IMPORTED_BOTS
	var seconds := SECONDS if map_id == &"" else IMPORTED_SECONDS
	for i in bots:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			minds.append(mind)
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	var world := FcBots.world_for(game)
	if map_id != &"":
		await _routes_warm(world)
		PhysicsServer3D.set_active(true)
	var digests := PackedStringArray()
	var raws: Array[PackedStringArray] = []
	var window := PackedStringArray()
	for tick_index in int(seconds * TICK_RATE):
		var tick := game.current_tick()
		game.tick(_think(game, players, minds, tick, window))
		if tick_index % 10 == 9:
			digests.append(" ".join(window).md5_text())
			raws.append(window.duplicate())
			window.clear()
		# One physics step every 8 ticks, never "a frame" (what the wall clock owes): the steps move the queries (ecaa619).
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var parallel := FcBotThreads.par_ticks
	remove_child(top)
	top.queue_free()
	await get_tree().process_frame
	FcBotThreads.threads = 0
	return [digests, kills[0], parallel, raws]


## Think and body tiers on for every bot (each coasts when nobody sees it): the match is played twice, to the same digests.
func _tiers() -> void:
	var tiers := FcBots.tiers
	var was := [tiers.above, tiers.body_above]
	tiers.above = 0
	tiers.body_above = 0
	var before := _sum(tiers.body_counts)
	var one := await _play(4)
	var coasted := _sum(tiers.body_counts) - before
	var two := await _play(4)
	tiers.above = was[0]
	tiers.body_above = was[1]
	_check(coasted > 0, "bots coasted on body tiers (%d answers above 1)" % coasted)
	_check(one[0].size() > 10 and one[0] == two[0], "and the match is deterministic (%d kills, %d)" % [one[1], two[1]])


## The tier's answers above 1 so far, the native tier's included (flushed by name: not every gs-bot level has it).
static func _sum(counts: Dictionary) -> int:
	if FcBots.tiers.has_method(&"_flush"):
		FcBots.tiers.call(&"_flush")
	var total := 0
	for k: Variant in counts:
		total += int(counts[k])
	return total


## gs-bot 40: with bot_threads 4 the brains' phases (bb_*) and world queries (bq_*) are timed on the workers and
## merged after the join, where they read 0 before; and timing changes nothing the bots do. By name: older gs-bot has neither.
func _brain_phases_threaded(match_digests: PackedStringArray) -> void:
	if not FcBots.brain_merge:
		for i in 3:
			_check(true, "(skipped: gs-bot %d has no threaded brain timers)" % GSAddonApi.build_level("gs_bot"))
		return
	var brain: GDScript = GSBotBrain
	var us: PackedInt64Array = brain.get(&"phase_us")
	var calls: PackedInt64Array = brain.get(&"phase_calls")
	us.fill(0)
	calls.fill(0)
	brain.set(&"phase_us", us)
	brain.set(&"phase_calls", calls)
	brain.set(&"phase_timers", true)
	var played := await _play(4)
	brain.set(&"phase_timers", false)
	var names: Array = brain.get(&"PHASES")
	us = brain.get(&"phase_us")
	calls = brain.get(&"phase_calls")
	var bb := 0
	var bq := 0
	for i in names.size():
		if String(names[i]).begins_with("bb_"):
			bb += us[i]
		else:
			bq += calls[i]
	var thinks := calls[0]
	us.fill(0)
	calls.fill(0)
	brain.set(&"phase_us", us)
	brain.set(&"phase_calls", calls)
	_check(played[2] > 100, "the profiled match ran through the parallel path (%d ticks)" % played[2])
	_check(bb > 0 and thinks > 0, "its brain phases are non-zero (%d us over %d thinks)" % [bb, thinks])
	_check(bq > 0 and played[0] == match_digests, "its world queries were counted (%d), and the timed match is the untimed one" % bq)

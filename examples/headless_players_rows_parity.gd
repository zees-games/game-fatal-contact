extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcHullGrid := preload("../game/fc_hull_grid.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNativeTick := preload("../game/fc_native_tick.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerPass := preload("../game/fc_player_pass.gd")
const FcRosterFill := preload("../game/fc_roster_fill.gd")
const FcRosterLeave := preload("../game/fc_roster_leave.gd")

## `sv_native_players_rows` (players call with rows filled up front, then `tick_filled`) and `sv_native_pre_states`
## (rows from the state columns) play the same 31-bot match as the per-row pre hook, bit for bit every tick, near and
## far body rates; `sv_native_fill` and `sv_native_leave` (the roster walked in gs-sim) play the state columns' match. Without the library or gs-player-controller level 60 only the hook lane runs.

const TICK_RATE := 66
const BOTS := 31
const SECONDS := 6.0
const FILL_LEVEL := 60

const SECTIONS := 1
const CHECKS := 13

var _entered := 0
var _completed := 0
## Native roster fill calls in the last [method _play]'s played ticks.
var _walk_calls := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the players call's rows filled in one gs-sim pass play the per-row hook's match to the bit")
	var native := ClassDB.class_exists(&"GSSimServerTick") and ClassDB.class_has_method(&"GSSimServerTick", &"pre") \
		and GSAddonApi.build_level("gs_player_controller") >= FILL_LEVEL
	if not native:
		print("no GSSimServerTick.pre or gs_player_controller below level %d: only the hook lane is exercised" % FILL_LEVEL)
	_entered += 1
	var by_state := native and ClassDB.class_has_method(&"GSSimServerTick", &"pre_states")
	if not by_state:
		print("no GSSimServerTick.pre_states (API 9): the state columns lane is not exercised")
	var fill_was := FcPlayerPass.rows_fill
	var states_was := FcPlayerPass.states_fill
	var pass_was := FcPlayerPass.enabled
	var players_was := FcNativeTick.players
	var events_was := FcHullGrid.events
	var walk_was := FcRosterFill.enabled
	var leave_was := FcRosterLeave.enabled
	FcRosterLeave.enabled = false
	FcRosterFill.enabled = false
	FcNativeTick.players = true
	FcHullGrid.events = true
	FcPlayerPass.enabled = true
	FcPlayerPass.rows_fill = false
	var hook := await _play()
	FcPlayerPass.rows_fill = true
	var lane := hook
	FcPlayerPass.states_fill = false
	if native:
		lane = await _play()
	FcPlayerPass.states_fill = true
	var states := lane
	if by_state:
		states = await _play()
	FcRosterFill.enabled = true
	var walk := states
	var walks := by_state and GSSim.has(&"roster_fill")
	if walks:
		walk = await _play()
	var walked := _walk_calls
	await _leaves(walk, walks and GSSim.has(&"roster_leave"))
	FcRosterLeave.enabled = leave_was
	FcRosterFill.enabled = walk_was
	FcPlayerPass.states_fill = states_was
	FcPlayerPass.rows_fill = fill_was
	FcPlayerPass.enabled = pass_was
	FcNativeTick.players = players_was
	FcHullGrid.events = events_was
	_check(hook[0].size() == int(SECONDS * TICK_RATE), "the match was played (%d ticks)" % hook[0].size())
	_check(hook[1] > 0 and hook[2] > 0, "bodies both ran and sat ticks out (%d run, %d skipped)" % [hook[1], hook[2]])
	var first := -1
	for i in mini(hook[0].size(), lane[0].size()):
		if hook[0][i] != lane[0][i]:
			first = i
			break
	_check(first == -1 and lane[0].size() == hook[0].size(), "every tick's states, gates, wishes and health are the hook's to the bit",
		"first differing tick %d" % first)
	_check(lane[1] == hook[1] and lane[2] == hook[2], "as many bodies ran and sat out (%d/%d, %d/%d)" % [lane[1], hook[1], lane[2], hook[2]])
	if native:
		_check(lane[3].x > 0 and lane[3].y == 0, "the rows lane filled every players call (%d filled, %d hooked)" % [lane[3].x, lane[3].y])
		_check(hook[3].x == 0 and hook[3].y > 0, "with the cvar off every call ran the hook (%d filled, %d hooked)" % [hook[3].x, hook[3].y])
	else:
		_check(true, "no library: the rows lane is not checked")
		_check(true, "no library: the hook lane is the only lane")
	_check(states[0] == lane[0], "the state columns lane plays the same match, volume marks included")
	if by_state:
		_check(states[4] == states[3].x and lane[4] == 0, "it answered every filled call, and none with the cvar off (%d of %d, %d)" % [
			states[4], states[3].x, lane[4]])
		_check(states[5], "rows widened in script after no answer give what the state columns give")
	else:
		_check(true, "no pre_states: its calls are not counted")
		_check(true, "no pre_states: nothing to widen")
	_check(walk[0] == states[0] and walk[1] == states[1] and walk[2] == states[2],
		"the roster walked in gs-sim plays the same match (%d/%d ran, %d/%d sat out)" % [walk[1], states[1], walk[2], states[2]])
	_check(not walks or (walked == walk[3].x and walked > 0), "it filled every call (%d of %d)" % [walked, walk[3].x])
	_completed += 1
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## The match of [param walk] again with its settled and quiet turns left in gs-sim, when [param native] has the pass.
func _leaves(walk: Array, native: bool) -> void:
	FcRosterLeave.enabled = true
	var left := walk
	var gone := -FcRosterLeave.taken
	var kept := -FcRosterLeave.refused
	var keys := [-FcGame.keys_idle, -FcGame.keys_ran]
	if native:
		left = await _play()
	gone += FcRosterLeave.taken
	kept += FcRosterLeave.refused
	_check(left[0] == walk[0] and left[1] == walk[1] and left[2] == walk[2],
		"the turns left in gs-sim play the same match (%d/%d ran, %d/%d sat out)" % [left[1], walk[1], left[2], walk[2]])
	# A gs-sim whose walk rows are off hands the pass no span at all.
	_check(gone >= 0 and (native or gone == 0), "%d turns left in gs-sim, %d handed back to script" % [gone, kept])
	print("  weapon keys at rest for %d turns, run for %d" % [keys[0] + FcGame.keys_idle, keys[1] + FcGame.keys_ran])


## Whether [param pass_]'s last gathered rows answer the same through pre_states and, widened, through pre.
func _widened_same(pass_: FcPlayerPass, count: int, tick: int) -> bool:
	if not pass_.run_states(count, tick, 1.0 / TICK_RATE, null, Vector3.ZERO, Vector3.ZERO):
		return false
	var got := pass_.out
	pass_.run_widened(count, tick, 1.0 / TICK_RATE)
	for k in count:
		if got.slice(k * 5, k * 5 + 4) != pass_.out.slice(k * 4, k * 4 + 4):
			return false
	return true


## One match: [per-tick digests, bodies run, bodies sat out, players calls (filled, hooked), calls by state columns, widened rows agree].
func _play() -> Array:
	var game := FcGame.new()
	game.name = "Arena_rows_%d" % (1 if FcPlayerPass.rows_fill else 0)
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
	var filled0 := FcPlayerPass.fill_calls
	var hooked0 := FcPlayerPass.hook_calls
	var states0 := FcPlayerPass.states_calls
	var walks0 := FcRosterFill.calls
	var digests := PackedStringArray()
	var ran := 0
	var sat := 0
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
				s.tick, s.mode, p.body_last_tick, p.body_d, p.ladder.wish.x, p.ladder.wish.z, p.ladder.now,
				1.0 if p.health.alive else 0.0, p.health.health, p._volumes_clear_tick, p._volumes_asked_tick,
				p._command.yaw, p._command.pitch, p._command.buttons, p._command.slot, float(p.aiming), float(p._view_owed), p._posture_tick,
				float(p.protected_view), p._muzzle.x, p._muzzle.y, p._muzzle.z, p.state_row._idle_tick, p.weapons._last_tick])
			if p.health.alive:
				if p.body_last_tick == tick:
					ran += 1
				else:
					sat += 1
		digests.append(row.to_byte_array().hex_encode().md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var calls := Vector2i(FcPlayerPass.fill_calls - filled0, FcPlayerPass.hook_calls - hooked0)
	var by_state := FcPlayerPass.states_calls - states0
	_walk_calls = FcRosterFill.calls - walks0
	var same := by_state > 0 and _widened_same(game._player_pass, BOTS, game.current_tick())
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return [digests, ran, sat, calls, by_state, same]


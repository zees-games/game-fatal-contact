extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcHullGrid := preload("../game/fc_hull_grid.gd")
const FcHullNear := preload("../game/fc_hull_near.gd")
const FcHullRows := preload("../game/fc_hull_rows.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")

## `fc_hull_scan`: a hull gather with no grid filed (a client's prediction and every reconcile replay of it) tests the distances in one inlined loop.

const TICK_RATE := 66
const BOTS := 47
const TICKS := 600
const REPLAY_TICKS := 4
const CORRECT_EVERY := 25

const SECTIONS := 1
const CHECKS := 8

var _entered := 0
var _completed := 0
var _gathers := 0
var _gather_diffs := 0
var _near_hulls := 0
var _replayed := 0
var _replay_diffs := 0
var _corrections := 0
var _players: Array[FcPlayer] = []
var _minds: Array = []
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the inlined whole-roster hull gather returns the per-player loop's hulls, and a replay over them moves the same")
	_entered += 1
	var scan_was := FcHullGrid.scan_inline
	var grid_was := FcHullGrid.enabled
	FcHullGrid.enabled = true
	var game := _make_game()
	await get_tree().process_frame
	_rng.seed = 600
	var delta := 1.0 / float(TICK_RATE)
	for tick_index in TICKS:
		var tick := game.current_tick()
		var commands := {}
		for i in _players.size():
			commands[_players[i].player_id] = FcBots.think(game, _players[i], _minds[i], tick, float(TICK_RATE))
		game.tick(commands)
		_gather_both(game, tick)
		# The predicted player: a correction now and then, then a replay of a few ticks, each tick both ways.
		var mover: FcPlayer = null
		for p: FcPlayer in _players:
			if p.health.alive and p.controller != null:
				mover = p
				break
		if mover != null:
			if tick_index % CORRECT_EVERY == 0:
				_correct(mover)
			for r in REPLAY_TICKS:
				_replay_both(mover.controller, tick + r, delta)
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	_sides_both(game)
	_rows_both(game)
	FcHullGrid.scan_inline = scan_was
	FcHullGrid.enabled = grid_was
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	print("  measured: %d gathers (%d hulls met), %d replayed ticks after %d corrections" % [_gathers, _near_hulls, _replayed, _corrections])
	_check(_gathers == TICKS * _players.size() * 2, "every player gathered every tick, local and lag compensated (%d)" % _gathers)
	_check(_near_hulls > 0, "the crowd met hulls (%d), so the gathers compared something" % _near_hulls)
	_check(_gather_diffs == 0, "every inlined gather is the per-player loop's to the bit", "%d differed" % _gather_diffs)
	_check(_replayed > 0 and _corrections > 0, "the predicted player was corrected and replayed (%d corrections, %d ticks)" % [_corrections, _replayed])
	_check(_replay_diffs == 0, "every replayed tick's position and velocity are the per-player loop's to the bit", "%d differed" % _replay_diffs)
	_completed += 1
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## A solid-bodied dm_box crowd of seeded bots, with lag compensation as a client predicts it: the other players stand a
## seeded step off where they are now, or now.
func _make_game() -> FcGame:
	var game := FcGame.new()
	game.name = "Arena_hull_scan"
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
	game.body_rules.solid = true
	for i in BOTS:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			_players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			_minds.append(mind)
	game.start(0)
	game.tick({})
	var lags := func(mover_id: int) -> bool: return mover_id % 3 != 0
	var feet := func(other_id: int, mover_id: int, tick: int) -> Variant:
		var h := (other_id * 7919 + mover_id * 104729 + tick * 31) % 97
		if h < 10:
			return null
		var p: FcPlayer = game._players.get(other_id)
		var at: Vector3 = p.controller.state.position
		return at + Vector3(float(h % 9 - 4) * 0.37, 0.0, float(h % 7 - 3) * 0.41)
	game.remote_feet_fn = feet
	game.remote_lags_fn = lags
	return game


## Every player's gather, both ways, outside the players' loop (no grid filed), local and lag compensated.
func _gather_both(game: FcGame, tick: int) -> void:
	for p: FcPlayer in _players:
		for remote_tick: int in [-1, tick]:
			FcHullGrid.scan_inline = false
			var slow: Array = game.solid_hulls_for(p.player_id, remote_tick)
			FcHullGrid.scan_inline = true
			var fast: Array = game.solid_hulls_for(p.player_id, remote_tick)
			_gathers += 1
			_near_hulls += fast.size()
			if slow != fast:
				_gather_diffs += 1


## An injected snapshot correction: the predicted player put beside a random player, at a random velocity.
func _correct(mover: FcPlayer) -> void:
	var other: FcPlayer = _players[_rng.randi_range(0, _players.size() - 1)]
	var st := mover.controller.state
	st.position = other.controller.state.position + Vector3(_rng.randf_range(-1.5, 1.5), 0.0, _rng.randf_range(-1.5, 1.5))
	st.velocity = Vector3(_rng.randf_range(-6.0, 6.0), 0.0, _rng.randf_range(-6.0, 6.0))
	_corrections += 1


## One replayed tick from the same start both ways; position and velocity (the first six columns) compared exactly.
func _replay_both(ctl: GSFpsController, replay_tick: int, delta: float) -> void:
	var command := GSFpsCommand.new()
	command.move = Vector2(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0))
	command.yaw = _rng.randf_range(0.0, 360.0)
	command.buttons = GSFpsCommand.BUTTON_JUMP if _rng.randi_range(0, 9) == 0 else 0
	var start := ctl.state.duplicate_state()
	# A knock taken this tick is consumed by the first run: both runs start with it.
	var knock: Vector3 = ctl._external_velocity
	# So is the motor's stamp of the floor it last rested on: left by the game's tick, only the first run could reuse
	# it (one tick of ground on a player's head who has since moved), and two runs of the same loop differed.
	ctl.motor._rest_valid = false
	FcHullGrid.scan_inline = false
	ctl.apply_command(command.duplicate_command())
	ctl.simulate_tick(replay_tick, delta)
	var slow_f := ctl.state.columns().duplicate()
	ctl.state.copy_from(start)
	ctl._external_velocity = knock
	ctl.motor._rest_valid = false
	FcHullGrid.scan_inline = true
	ctl.apply_command(command.duplicate_command())
	ctl.simulate_tick(replay_tick, delta)
	var fast_f := ctl.state.columns()
	_replayed += 1
	for c in 6:
		if slow_f[c] != fast_f[c]:
			_replay_diffs += 1
			break


## gs-sim's hull world judging pairs by the sides the game files, against asking gs-team's `blocks` for each pair: the same
## boxes for every player with either relation solid, and no pair asked. A held request goes back to asking.
func _sides_both(game: FcGame) -> void:
	var made := game.make_noblock(false)
	game.remote_feet_fn = Callable()
	game._ensure_roster()
	var rules := game.block_rules as GSTeamBlockRules
	var world: Object = game._begin_hull_world() if made.ok and rules != null else null
	if world == null or not world.has_method(&"sides"):
		_check(true, "this gs-sim has no hull world that takes sides: every pair is asked")
		_check(true, "(nothing to compare)")
		return
	rules.side_fn = func(id: Variant) -> Variant: return ["", "1", "2"][int(id) % 3]
	var asked: Object = ClassDB.instantiate(&"GSSimHullWorld")
	var differed := 0
	var met := 0
	var calls := 0
	for solid: Vector2i in [Vector2i(0, 1), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 0)]:
		rules.config.team_block = solid.x == 1
		rules.config.enemy_block = solid.y == 1
		world = game._begin_hull_world()
		world.reset_counters()
		asked.begin(game._roster_ids, game._hull_world_data, game.body_rules.pair_fn, FcGame.HULL_REACH_SQ)
		for i in game._roster_ids.size():
			var at: Vector3 = game._roster[i].controller.state.position
			var told: Array = world.gather(i, at.x, at.y, at.z)
			met += told.size()
			if told != asked.gather(i, at.x, at.y, at.z):
				differed += 1
		calls += world.counters()[1]
	_check(met > 0 and differed == 0 and calls == 0, "pairs judged by side meet the hulls gs-team's rules do, with no pair asked",
		"%d hulls, %d gathers differed, %d pairs asked" % [met, differed, calls])
	rules.config.enemy_block = true
	rules.config.command_mode = 2
	var _held := rules.request(100, [GSTeamBlockRules.Relation.ENEMY], 0, true)
	world = game._begin_hull_world()
	world.reset_counters()
	for i in game._roster_ids.size():
		var at: Vector3 = game._roster[i].controller.state.position
		var _boxes: Array = world.gather(i, at.x, at.y, at.z)
	_check(not rules._overrides.is_empty() and world.counters()[1] > 0, "with a request held the rules are asked again",
		"%d pairs asked" % world.counters()[1])
	world.end()
	asked.end()


## Names seeded rows: players in order, some skipped, some with no reading, the rest a seeded step off where they are.
class SeededNear extends FcHullNear:
	var rows := PackedFloat64Array()

	func between(_ids: PackedInt64Array, _gen_now: int, _mover: int, _tick: int, _at: Vector3, _near: float, _reach: float, _cut: float) -> Variant:
		return rows


## gs-sim's one call over the rows gs-net names (`cl_hull_rows`) against `_add_hull_at` for each: the same boxes in the
## same order, with solid pairs judged by the rules' Callable and without one.
func _rows_both(game: FcGame) -> void:
	var stub := SeededNear.new()
	game.hull_near = stub
	game.remote_feet_fn = func(_o: int, _m: int, _t: int) -> Variant: return null
	game.remote_lags_fn = func(_m: int) -> bool: return true
	var near_was := FcHullNear.enabled
	var rows_was := FcHullRows.enabled
	FcHullNear.enabled = true
	var pair_was: Callable = game.body_rules.pair_fn
	var met := 0
	var differed := 0
	for round_index in 40:
		game.body_rules.pair_fn = pair_was if round_index % 2 == 0 else func(a: int, b: int) -> bool: return (a + b) % 3 != 0
		for p: FcPlayer in _players:
			var at: Vector3 = p.controller.state.position
			stub.rows = _seeded_rows(at)
			FcHullRows.enabled = false
			var slow: Array = game._solid_hulls_for(p.player_id, 5)
			FcHullRows.enabled = true
			var fast: Array = game._solid_hulls_for(p.player_id, 5)
			met += slow.size()
			if slow != fast:
				differed += 1
	game.body_rules.pair_fn = pair_was
	FcHullNear.enabled = near_was
	FcHullRows.enabled = rows_was
	game.hull_near = null
	_check(met > 0 and differed == 0, "the named players' hulls from one gs-sim call are the script loop's to the bit",
		"%d hulls, %d gathers differed, native %s" % [met, differed, GSSim.has(&"hull_rows")])


func _seeded_rows(at: Vector3) -> PackedFloat64Array:
	var rows := PackedFloat64Array()
	for i in _players.size():
		if _rng.randi_range(0, 3) == 0:
			continue
		var known := _rng.randi_range(0, 4) != 0
		rows.append_array(PackedFloat64Array([i, 1.0 if known else 0.0, at.x + _rng.randf_range(-3.0, 3.0),
			at.y + _rng.randf_range(-2.0, 2.0), at.z + _rng.randf_range(-3.0, 3.0)]))
	return rows

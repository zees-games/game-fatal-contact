extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcHullGrid := preload("../game/fc_hull_grid.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")

## `fc_hull_scan`: a hull gather with no grid filed (a client's prediction and every reconcile replay of it) tests the
## distances in one inlined loop. Over a seeded 600-tick crowd with injected snapshot corrections (the predicted player
## put somewhere else, as a rewind does) and replays of four ticks after each, every gather of every player, lag
## compensated or not, returns the per-player loop's hulls, and the replayed player's position and velocity are the
## per-player loop's to the bit.

const TICK_RATE := 66
const BOTS := 47
const TICKS := 600
const REPLAY_TICKS := 4
const CORRECT_EVERY := 25

const SECTIONS := 1
const CHECKS := 5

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
	FcHullGrid.scan_inline = false
	ctl.apply_command(command.duplicate_command())
	ctl.simulate_tick(replay_tick, delta)
	var slow_f := ctl.state.columns().duplicate()
	ctl.state.copy_from(start)
	ctl._external_velocity = knock
	FcHullGrid.scan_inline = true
	ctl.apply_command(command.duplicate_command())
	ctl.simulate_tick(replay_tick, delta)
	var fast_f := ctl.state.columns()
	_replayed += 1
	for c in 6:
		if slow_f[c] != fast_f[c]:
			_replay_diffs += 1
			break

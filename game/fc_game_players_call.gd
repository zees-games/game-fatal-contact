@tool
extends "fc_game_input.gd"

## The batched loop's native players call (`sv_native_players`: gs-player-controller's one call for every live
## player's pre, motor and post rows); and the second half of each batched player's tick; split out of fc_game_tick.gd for file size.


## gs-player-controller's level whose batched call takes rows the game filled ([code]tick_filled[/code]).
const FILL_LEVEL := 60
const FcPlayerRow := preload("fc_player_row.gd")
const FcWalkRows := preload("fc_walk_rows.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcWalkSpans := preload("fc_walk_spans.gd")
const FcGrenadeCook := preload("fc_grenade_cook.gd")
const FcWalkHeld := preload("fc_walk_held.gd")


## Whether `sv_native_players` has gs-player-controller's batched call (made once; FcNativeTick says loudly when not).
func _players_call_ready() -> bool:
	if not _ctl_tried:
		_ctl_tried = true
		_ctl_batch = FcNativeTick.make_players()
		if _ctl_batch != null:
			_ctl_controllers = _ctl_batch.controllers
			_pc_pre_fn = _pc_pre
			_pc_live_fn = _pc_live
			_pc_input_fn = _pc_input
			_pc_post_fn = _pc_post
			_pc_span_fn = _pc_span
			_pc_span_post_fn = _pc_span_post
			_pc_fill_ready = GSAddonApi.build_level("gs_player_controller") >= FILL_LEVEL
			if FcPlayerPass.rows_fill and not _pc_fill_ready:
				push_error("FcGame: sv_native_players_rows 1 needs gs_player_controller level %d (tick_filled); the per-row pre hook runs instead" % FILL_LEVEL)  # perf-lint: allow string_build once, when the call is first made
	return _ctl_batch != null


## The batched loop's two passes as one gs-player-controller call (`sv_native_players`) in the same order: [method _pc_pre] before the
## controller, [method _pc_live] before a row finishes, [method _pc_post] after it. [param fine]: the fine probe's per-player laps
## (`pl_*`, `pp_*`, `po_*`); the controller's own laps are inside the call, under `p_controller`.
func _tick_players_call(delta: float, hull_world: Object, shots: Array[GSShot], ids: Array[int],
		knife_charge: bool, surfing: bool, rows: GSFpsTickEvents, fine: bool) -> void:
	var n := ids.size()
	var _r: Variant = _ctl_batch.resize(n)
	var filled := FcPlayerPass.rows_fill and _pc_fill_ready and _player_pass.fill_ready()
	var fill := _roster_fill_ready(surfing) if filled else null
	if fill != null:
		fill.roster(_players, ids, _ctl_controllers)
	else:
		for i in range(n):
			_ctl_controllers[i] = (_players[ids[i]] as FcPlayer).controller
	_pc_ids = ids
	_pc_shots = shots
	_pc_hull_world = hull_world
	_pc_delta = delta
	_pc_knife = knife_charge
	_pc_surfing = surfing
	_pc_fine = fine
	_pc_post_lane = FcPlayer.posture_native and GSSim.has(&"players")
	if _pc_post_lane and _post_native == null:
		_post_native = FcPlayer.make_native_post()
	_pc_post_from = _motor_batch if _pc_post_lane and _motor_post_row else null
	_demo_gated = FcHullGrid.demo_flush_gate and demo_stats != null
	if demo_stats != null:
		demo_stats.begin_tick()
	_pc_mark_due = FcPlayer.mechanics_native
	var spans := _spans_ready()
	if spans or _pc_spans_set:
		_pc_spans_set = spans
		_ctl_batch.span = _pc_span_fn if spans else _pc_no_span
		_ctl_batch.span_post = _pc_span_post_fn if spans else _pc_no_span
		if FcWalkRows.rests_ready():
			_ctl_batch.span_rests = spans and _rust_tick.guns.turns_on
	_pc_turns = _roster_turn.ready(_tick, delta, map, hull_world, _protect_anchor) if _rust_tick.guns.armed and _demo_leaves() and _hull_grid.files_alone() else null
	_offer_turns(fine)
	FcPlayerPass.tally_fill(filled)
	var _motored: Variant
	if filled:
		# sv_native_players_rows: every row's input, then the roster's body gates and ladder wishes in one gs-sim call,
		# then the controller batch without a script hook before its rows.
		if fill != null:
			_pc_fill_native(fill)
		else:
			_pc_fill(n)
		_motored = _ctl_batch.tick_filled(_motor_batch, _tick, rows, _pc_live_fn, _pc_post_fn)
	else:
		_motored = _ctl_batch.tick(_motor_batch, _tick, rows, _pc_pre_fn, _pc_live_fn, _pc_post_fn)
	# The roster's activity in one call (sv_native_activity): _pc_pre marked every row that reached the note with 0.
	_activity.note(ids, _batch_rows, _tick, _activity_stride_now() if _activity.active else 1)
	if _pc_mark_due:
		# No row reached its finish: the marks still run, as between the two passes.
		_pc_mark_due = false
		_volume_pre.mark(_tick, ids, _players, _ctl_batch.rows)
	FcHullGrid.batch_faults += int(_ctl_batch.faults)
	_ctl_batch.faults = 0
	_pc_hull_world = null
	_pc_turns = null
	_pc_post_from = null
	FcNativeTick.player_calls += 1


## Pass one's part of row [param i]: the input and the tick start, then the body's delta (-1 leaves the row out).
func _pc_pre(i: int) -> float:
	if _pc_fine and _pc_ret != 0:
		# The controller's start and the motor batch's add for the row before (fine only).
		FcFrameProbe.add(&"c_begin_add", _pc_ret)
		_pc_ret = 0
	var id: int = _pc_ids[i]
	var player: FcPlayer = _players[id]
	_batch_rows[i] = -1
	if not player.health.alive:
		return -1.0
	var t_fine := Time.get_ticks_usec() if _pc_fine else 0
	var controller := player.controller
	if not _falls_on: _pre_vy[id] = controller.state.velocity.y
	var pair := _batched_input(id, player, _batch_pairs[i], _pc_knife, _pc_surfing, t_fine)
	if pair.is_empty():
		return -1.0
	# Past _batched_input's activity note (only the row's -1 / not -1 is read, by the activity lane).
	_batch_rows[i] = 0
	_batch_pairs[i] = pair
	if _pc_fine:
		FcFrameProbe.add(&"pl_pre", t_fine)
		t_fine = Time.get_ticks_usec()
	player.tick_pre(_tick, pair[0])
	var t_ctl := Time.get_ticks_usec()
	# Below zero: the controller does not tick (not started, or a far bot's body sitting this tick out); the rest still runs.
	var d := player.body_delta(_tick, _pc_delta, controller.current_command)
	player.ctl_usec = Time.get_ticks_usec() - t_ctl
	if _pc_fine:
		FcFrameProbe.lap(&"c_delta", t_ctl)
		FcFrameProbe.add(&"pl_sim", t_fine)
		_pc_ret = Time.get_ticks_usec()
	return maxf(d, 0.0)


## The players call's rows pass (`sv_native_players_rows`): [method _pc_pre] for all [param n] rows as two plain loops around one gs-sim call
## ([code]GSSimServerTick.pre[/code] through FcPlayerPass), writing the controller batch's [code]deltas[/code] (-1 leaves a row out).
func _pc_fill(n: int) -> void:
	# The game's own column, handed to the batch once at the end (_ctl_batch is untyped: gs-player-controller may be absent).
	var deltas := _pc_deltas
	if deltas.size() != n:
		var _d := deltas.resize(n)
	_player_pass.begin(n)
	var by_state := _player_pass.states_ready(n)
	var states := _player_pass.states
	var rows_in := _player_pass.rows
	if _pass_index.size() < n:
		_pass_index.resize(n)
	var k := 0
	var t_fine := 0
	for i in range(n):
		var id: int = _pc_ids[i]
		var player: FcPlayer = _players[id]
		_batch_rows[i] = -1
		deltas[i] = -1.0
		if not player.health.alive:
			continue
		if _pc_fine:
			t_fine = Time.get_ticks_usec()
		if not _falls_on: _pre_vy[id] = player.controller.state.velocity.y
		var pair := _batched_input(id, player, _batch_pairs[i], _pc_knife, _pc_surfing, t_fine)
		if pair.is_empty():
			continue
		# Past _batched_input's activity note (only the row's -1 / not -1 is read, by the activity lane).
		_batch_rows[i] = 0
		_batch_pairs[i] = pair
		if _pc_fine:
			FcFrameProbe.add(&"pl_pre", t_fine)
		if by_state:
			states[k] = player.controller.state._f
			player.pre_head(_tick, pair[0], rows_in, k * FcPlayerPass.HEAD)
		else:
			player.pre_row(_tick, _pc_delta, pair[0], rows_in, k * FcPlayerPass.IN)
		_pass_index[k] = i
		k += 1
	_pc_deltas = deltas
	if k > 0:
		_pc_fill_run(k, by_state)
	_ctl_batch.deltas = _pc_deltas


## gs-sim's roster fill when this tick may use it: no surf rides or activity notes to run between rows. A recording never
## turns it off: [method _pc_fill_native] is timed whole (`pl_rows`).
func _roster_fill_ready(surfing: bool) -> Object:
	if surfing or not FcPlayerPass.states_fill or not _activity.active \
			or (not FcPlayer.lean_tick and surf_rides != null):
		return null
	return _roster_fill.ready(INPUT_KEYS)


## [method _pc_fill] by gs-sim over the players' own objects ([param fill]): script runs only for the inputs that need it.
func _pc_fill_native(fill: Object) -> void:
	FcRosterFill.calls += 1
	var t_fill := Time.get_ticks_usec() if _pc_fine or FcNativePhases.timing else 0
	var gathered: int = fill.heads(_pc_ids, _batch_pairs, null if _falls_on else _pre_vy, _pc_input_fn, _keys_rest(), _tick)
	_batch_rows = fill.rows()
	var usable := false
	var volumes: Object = null
	var marks := _pc_mark_due and gathered > 0
	if marks:
		var first: FcPlayer = _players[_pc_ids[fill.first()]]
		usable = _volume_pre.can_mark(first._map)
		volumes = _volume_pre.volumes() if usable else null
		_pc_mark_due = false
	_pc_deltas = fill.apply(_tick, _pc_delta, FcPlayer.BODY_MAX_GAP, volumes, _volume_pre.BELOW, _volume_pre.ABOVE,
			marks, usable and volumes == null)
	_ctl_batch.deltas = _pc_deltas
	if FcNativePhases.timing:
		FcNativePhases.native_us[FcNativePhases.US_FILL] += Time.get_ticks_usec() - t_fill
	var tallies: PackedInt64Array = fill.tallies()
	keys_idle += tallies[0]
	FcPlayer.body_skipped += tallies[1]
	_player_pass.tally_native(tallies[3], tallies[2])
	if _pc_fine:
		FcFrameProbe.lap(&"pl_rows", t_fill)


## Row [param i]'s input for the roster fill: 1 when the row ticks, plus 2 while the rows after it may count as idle.
func _pc_input(i: int) -> int:
	var id: int = _pc_ids[i]
	var pair := _batched_input(id, _players[id], _batch_pairs[i], _pc_knife, _pc_surfing,
			Time.get_ticks_usec() if _pc_fine else 0)
	var told := 2 if _keys_rest() else 0
	if pair.is_empty():
		return told
	_batch_pairs[i] = pair
	return told | 1


## [method _pc_fill]'s gs-sim call over its [param k] gathered rows, and the answers written back. [param by_state]: the
## rows are state columns (`sv_native_pre_states`), whose answer also holds the volume marks [method _pc_live] would ask.
func _pc_fill_run(k: int, by_state: bool) -> void:
	var t_run := Time.get_ticks_usec() if _pc_fine else 0
	var stride := FcPlayerPass.OUT
	var marks := false
	var all_clear := false
	if not by_state:
		_player_pass.run(k)
	else:
		var first: FcPlayer = _players[_pc_ids[_pass_index[0]]]
		var usable := _pc_mark_due and _volume_pre.can_mark(first._map)
		var volumes: Object = _volume_pre.volumes() if usable else null
		if _player_pass.run_states(k, _tick, _pc_delta, volumes, _volume_pre.BELOW, _volume_pre.ABOVE):
			stride = FcPlayerPass.STATES_OUT
			marks = _pc_mark_due
			all_clear = usable and volumes == null
			_pc_mark_due = false
		else:
			_player_pass.run_widened(k, _tick, _pc_delta)
	if _pc_fine:
		FcFrameProbe.lap(&"pl_rows", t_run)
	var out := _player_pass.out
	var deltas := _pc_deltas
	for j in range(k):
		var i: int = _pass_index[j]
		var player: FcPlayer = _players[_pc_ids[i]]
		var t_ctl := Time.get_ticks_usec()
		# Below zero: the controller does not tick (not started, or a far bot's body sitting this tick out); the rest still runs.
		deltas[i] = maxf(player.pre_apply(_tick, out, j * stride), 0.0)
		player.ctl_usec = Time.get_ticks_usec() - t_ctl
		if marks:
			player._volumes_asked_tick = _tick
			if all_clear or out[j * stride + 4] == 1.0:
				player._volumes_clear_tick = _tick
	_pc_deltas = deltas


## Whether row [param i]'s player is still alive to finish (an earlier turn may have killed it); the first one asked
## runs the volume marks over every prepared row.
func _pc_live(i: int) -> bool:
	if _pc_fine and _pc_ret != 0:
		FcFrameProbe.add(&"c_begin_add", _pc_ret)
		_pc_ret = 0
	if _pc_mark_due:
		_pc_mark_due = false
		_volume_pre.mark(_tick, _pc_ids, _players, _ctl_batch.rows)
	if _pc_fine:
		_pc_runs = _motor_batch.runs
		_pc_ret = Time.get_ticks_usec()
	return (_players[_pc_ids[i]] as FcPlayer).health.alive


## The rest of row [param i]'s tick after its controller ([param told]: the motor batch's answer).
func _pc_post(i: int, row: int, told: bool) -> void:
	if _pc_fine and _pc_ret != 0:
		# The motor batch's finish (the row that ran the native solve, or only took its answer) and the controller's end.
		FcFrameProbe.add(&"c_fin_end_run" if _motor_batch.runs != _pc_runs else &"c_fin_end_apply", _pc_ret)
		_pc_ret = 0
	if FcPlayer.walk_lean and (row >= 0 or (_pc_spans_set and _rust_tick.guns.armed)) and _pc_post_lane and not _surf_after and not FcWeaponCensus.on:
		if row >= 0 and not told and FcWalkHeld.ready() and _pc_spans_set and _rust_tick.guns.armed:
			_pc_post_held(i, row)
			return
		if _head_due or _lanes_due:
			_run_roster_spans()
		if (row >= 0 and _walk_settled(i, told)) or (_pc_turns != null and _turn_taken(i, row, told)):
			return
	var id: int = _pc_ids[i]
	_finish_batched_player(i, row, id, _players[id], _pc_delta, _pc_hull_world, _pc_shots, _pc_fine, _pc_post_lane,
			_pc_post_from, true, told)


## [method _pc_post] of a player whose motor ran in script: when the players after him wait for theirs, the roster's passes come
## after his turn, for the rest of the roster.
# hot-script: once per player whose motor is script; it only decides when to ask the native passes
func _pc_post_held(i: int, row: int) -> void:
	var motor_rows: PackedInt32Array = _ctl_batch.rows
	var due := _head_due
	var waits := FcWalkHeld.waits(i, motor_rows, _motor_batch)
	if due and not waits:
		_run_roster_spans()
		due = false
	# His own turn asks for itself while the passes wait.
	_head_due = false
	if due or not (_walk_settled(i, false) or (_pc_turns != null and _turn_taken(i, row, false))):
		var id: int = _pc_ids[i]
		_finish_batched_player(i, row, id, _players[id], _pc_delta, _pc_hull_world, _pc_shots, _pc_fine, _pc_post_lane,
				_pc_post_from, true, false)
	if not due and (motor_rows.size() - i <= FcWalkHeld.least or not FcWalkHeld.waits(i, motor_rows, _motor_batch)):
		return
	_walk_held.over(i + 1, _tick)
	# Still due when the next player's motor is script's too.
	_head_due = due
	var next := FcWalkHeld.next_row(i, motor_rows)
	if next < 0 or not _motor_batch.answered(next):
		return
	_head_due = _native_tick_on and FcPostHeadPass.enabled and _head_pass.ready_on(_native_tick.native)
	if _head_due:
		FcWalkHeld.asks += 1
		_run_roster_spans()


## The roster's passes for the players whose turns are to come, and the runs their turns may be taken in, by the answers.
# hot-script: calls the native passes in order, once or twice a tick
func _run_roster_spans() -> void:
	_batch_rows = _walk_held.hide(_batch_rows, _tick)
	_run_roster_passes(_pc_fine)
	_batch_rows = _walk_held.show(_batch_rows)
	var bodies: bool = _rust_tick.guns.armed
	if _pc_spans_set and (not bodies or _walk_rows.answered == _tick) and _walk_spans.mark(_tick, _pc_ids, _players, bodies):
		_ctl_batch.span_rows = _walk_spans.rows


## Whether gs-sim finished row [param i]'s player ([code]FcRosterTurn[/code]); false left it untouched.
# native-twin: GSSimRosterTurn.take_rest
func _turn_taken(i: int, row: int, told: bool) -> bool:
	var id: int = _pc_ids[i]
	var player: FcPlayer = _players[id]
	if player._quiet_tick == _tick:
		return false  # The settled pass has answered it.
	var rests := row < 0
	if (rests and not FcRosterTurn.rests_ready()) or not player.rust_turn or (not rests and player._head_tick != _tick) or (not _pc_readers.is_empty() and _pc_readers.has(i)):
		return false
	var t_ctl := Time.get_ticks_usec()
	var said := 0
	if rests:
		said = _pc_turns.take_rest(id, player, _batch_pairs[i])
	elif FcRosterTurn.heads_ready():
		said = _pc_turns.take_headed(id, player, _batch_pairs[i], told)
	else:
		said = _pc_turns.take(id, player, _batch_pairs[i], told)
	var headed := said & FcRosterTurn.HEADED != 0
	if headed:
		FcRosterTurn.headed += 1
	if said & FcRosterTurn.TAKEN == 0:
		FcRosterTurn.refused += 1
		if headed:
			_finish_headed(i, row, id, player, told, said & FcRosterTurn.CARRIED != 0)
		return headed
	FcRosterTurn.taken += 1
	FcRosterTurn.rested += int(rests)
	FcFrameProbe.add(&"p_controller", t_ctl - player.ctl_usec)
	if said & FcRosterTurn.CARRIED != 0 and not rests:
		_motor_batch.moved_after(row)
	if not headed:
		FcPlayer.head_fast += 1
		if map.mechanics != null:
			FcPlayer.mechanics_skips += 1
	if said & FcRosterTurn.STIRRED != 0:
		_settled_pass.clean = false
	if said & FcRosterTurn.UNPROTECTED != 0:
		post_outcome_fast_count += 1
	return true


## [method _finish_batched_player] from the head on, for a player whose head [code]take_headed[/code] ran and then handed back (the map
## killed it, or it holds a flag now). [param carried]: the head moved it.
# native-twin: GSSimRosterTurn.take_headed
func _finish_headed(i: int, row: int, id: int, player: FcPlayer, told: bool, carried: bool) -> void:
	var move: GSFpsCommand = _batch_pairs[i][0]
	var fire: GSWeaponCommand = _batch_pairs[i][1]
	player._post_tail(_tick, _pc_delta, fire)
	if player.rust_turn:
		_order_turn(id, player, move)
	if player._post_moved or demo_stats != null:
		_settled_pass.clean = false
	var alive := player.health.alive
	_hull_grid.turned(_pc_hull_world, id, player, player.controller.state.position, not told or carried, alive)
	if row >= 0 and (carried or not alive):
		_motor_batch.moved_after(row)
	if demo_stats != null:
		_demo_after(id, player, move, fire, _pc_shots)


## Whether the play statistics leave this tick's turns to gs-sim: they are off, or read only the players of
## [member _pc_readers], whose turns stay whole. Every match has them, recording or not.
# hot-script: one look a tick at a script object; the walk over the players only runs while a server records
func _demo_leaves() -> bool:
	_pc_readers.clear()
	if demo_stats == null:
		return true
	var whole := demo_stats.whole_turns() if _demo_gated else FcDemoSource.WHOLE_ALL
	if whole == FcDemoSource.WHOLE_READ:
		for i in range(_pc_ids.size()):
			if demo_stats.after_reads(_players[_pc_ids[i]]):
				_pc_readers.append(i)
	return whole != FcDemoSource.WHOLE_ALL


## Gives this tick's turn roster to the guns, and to gs-player-controller's batch when a run of turns can end whole in gs-sim.
# native-twin: GSSimRosterTurn.run
func _offer_turns(fine: bool) -> void:
	_rust_tick.guns.turn_roster = _pc_turns
	if _pc_turns != null:
		_leave_grenades()
	if not FcRosterTurn.runs_ready():
		return
	if _pc_turns != null and not _pc_ids.is_empty():
		_roster_turn.reach(map, _volume_pre, _motor_batch, (_players[_pc_ids[0]] as FcPlayer).controller.motor.tunables.gravity)
	if not _pc_active_fn.is_valid():
		_pc_active_fn = _pc_active
	var lean := _pc_turns != null and not fine and FcPlayer.walk_lean and _pc_post_lane and not _surf_after and not FcWeaponCensus.on
	_ctl_batch.active = _pc_active_fn if lean else _pc_no_span


## A grenade in hand is filtered by script every tick ([code]FcGrenadeCook[/code]): its holder joins [member _pc_readers].
# hot-script: a slot compare per player; a throw cooked in gs-sim's turn would never be forced out of the hand
func _leave_grenades() -> void:
	for i in range(_pc_ids.size()):
		var player: FcPlayer = _players[_pc_ids[i]]
		if (player.nade_latch or FcGrenadeCook.in_hand(player)) and not _pc_readers.has(i):
			_pc_readers.append(i)


## gs-player-controller's active hook: gs-sim ends the controllers and takes the turns of the moving and fighting players
## from row [param from] on, player by player, until a row is the script's. Empty took none.
# native-twin: GSSimRosterTurn.run
func _pc_active(ticks: Object, events: GSFpsTickEvents, from: int) -> PackedInt64Array:
	if _pc_mark_due or _head_due or _lanes_due:
		# The first row to finish runs the roster's passes, which the turns read.
		return PackedInt64Array()
	var t_run := Time.get_ticks_usec()
	var said := _roster_turn.run(ticks, _ctl_batch, _motor_batch, events, from, _pc_spans_set, _pc_readers, _players, _pc_ids, _batch_pairs)
	if said.is_empty():
		return said
	var turns := said[FcRosterTurn.TURNS]
	FcFrameProbe.add_spent(&"p_controller", Time.get_ticks_usec() - t_run + said[FcRosterTurn.SPENT])
	FcPlayer.head_fast += turns
	if map.mechanics != null:
		FcPlayer.mechanics_skips += turns
	if said[FcRosterTurn.STIRS] > 0:
		_settled_pass.clean = false
	post_outcome_fast_count += said[FcRosterTurn.LET_GO]
	return said


## Whether this tick's settled neighbours are taken together (`sv_native_walk`): the hull world files the cells alone and
## nothing watches the rows one by one, as [method _pc_post]'s lean branch asks.
func _spans_ready() -> bool:
	return FcWalkSpans.enabled and FcSettledPass.enabled and FcPlayer.walk_lean and _pc_post_lane \
			and not _surf_after and not FcWeaponCensus.on and _hull_grid.files_alone() \
			and _native_tick.native != null and FcWalkSpans.available() \
			and (not _rust_tick.guns.turns_on or FcWalkRows.turns_ready())


## gs-player-controller's span hook: the row the run of settled and quiet turns from [param from] on ends before.
func _pc_span(from: int, limit: int) -> int:
	if _walk_rows.answered == _tick:
		return _walk_rows.reach(from, limit, _native_tick.native)
	return _walk_spans.reach(from, limit, _tick, _pc_ids, _players, _batch_pairs, _settled_pass, _native_tick.native)


## What the turns [method _pc_span] took leave behind; gs-sim filed their hulls.
func _pc_span_post(from: int, to: int) -> void:
	var spent := 0
	var queued := _walk_rows.answered == _tick and _walk_rows.queues
	var motor_rows: PackedInt32Array = _ctl_batch.rows
	if queued and _walk_rows.overruled:
		# Before any turn, which may flush the queue.
		for i in range(from, to):
			var walked: FcPlayer = _players[_pc_ids[i]]
			if walked._settled_tick != _tick:
				_spread_pass.withdraw(walked)
	elif queued or (_walk_rows.answered == _tick and _walk_rows.bodies):
		var words := _walk_rows.left(from, to)
		if words.size() == to - from:
			var leave := _roster_leave.ready(_pc_delta)
			FcFrameProbe.add_spent(&"p_controller", _span_left(from, words) if leave == null else _span_left_native(leave, from, words))
			return
	for i in range(from, to):
		var id: int = _pc_ids[i]
		var player: FcPlayer = _players[id]
		if player._settled_tick == _tick:
			_settled_pass.leave(player, _tick, _pc_delta, _batch_pairs[i][1], _spread_pass, queued)
			_post_unprotected(id, player)
			spent += player.ctl_usec
		else:
			spent += _span_quiet(i, motor_rows[i], id, player)
	FcFrameProbe.add_spent(&"p_controller", spent)


## [method _span_left] by gs-sim ([param leave]), one row at a time in script where it stops.
func _span_left_native(leave: Object, from: int, words: PackedInt32Array) -> int:
	var spent := 0
	var gates := int(FcHullGrid.enabled) * FcRosterLeave.HULLS + int(map.mechanics != null) * FcRosterLeave.MECHANICS
	var at := 0
	while true:
		at = leave.take(_players, _pc_ids, _batch_pairs, words, from, at, _tick, _settled_pass._out, gates, _protect_anchor)
		# Ahead of the script's row, whose own turn is ordered after these.
		_rust_tick.guns.take_orders(leave.orders())
		if _roster_leave.follows:
			for player: FcPlayer in leave.sprinters():
				_spread_pass.put(player, _tick)
		if at < 0:
			break
		spent += _span_left(from + at, words.slice(at, at + 1))
		FcRosterLeave.refused += 1
		at += 1
	var told: PackedInt64Array = leave.tallies()
	_count_left(told[0], told[1], told[2])
	_spread_pass._due += told[0]
	if told.size() > 6:
		FcWalkRows.quiet_lean -= told[5]
		_spread_pass._due -= told[6]
	post_outcome_fast_count += told[3]
	FcRosterLeave.taken += told[0] + told[2]
	return spent + told[4]


## [method _pc_span_post] with [param words] from [method FcWalkRows.left]. Returns the microseconds the controllers took.
func _span_left(from: int, words: PackedInt32Array) -> int:
	var spent := 0
	var lean := 0
	var cooled := 0
	var quiet := 0
	var out := _settled_pass._out
	var anchored := not _protect_anchor.is_empty()
	var motor_rows: PackedInt32Array = _ctl_batch.rows
	for k in range(words.size()):
		var i := from + k
		var word := words[k]
		var id: int = _pc_ids[i]
		var player: FcPlayer = _players[id]
		var fire: GSWeaponCommand = _batch_pairs[i][1]
		# The script's own marks may have refused a quiet turn gs-sim took: [method _span_quiet] asks them.
		if word < 0 or ((word & FcPlayer.LEFT_QUIET) != 0 and ((word & FcPlayer.LEFT_FRESH) != 0 or player._quiet_tick != _tick)):
			spent += _span_quiet(i, motor_rows[i], id, player)
			continue
		spent += player.ctl_usec
		if (word & FcPlayer.LEFT_QUIET) != 0:
			player.settled_again(_tick, _pc_delta, fire, out[player._settled_at + 1], word)
			if player.rust_turn:
				_order_turn(id, player, _batch_pairs[i][0])
			else:
				_queue_post(id, player, _batch_pairs[i][0], _pc_post_from, motor_rows[i])
			quiet += 1
			continue
		if (word & FcPlayer.LEFT_FRESH) != 0:
			_settled_pass.leave(player, _tick, _pc_delta, fire, _spread_pass, true)
			_post_unprotected(id, player)
			continue
		player.settled_again(_tick, _pc_delta, fire, out[player._settled_at + 1], word)
		if anchored:
			_protect_anchor.erase(id)
		if (word & FcPlayer.LEFT_SPRINT) != 0:
			_spread_pass.put(player, _tick)
		else:
			_spread_pass._due += 1
		lean += 1
		cooled += int((word & FcPlayer.LEFT_COOL) != 0)
	_count_left(lean, cooled, quiet)
	return spent


## Counts [param lean] settled turns, of them [param cooled] with a cooling weapon, and [param quiet] quiet ones.
func _count_left(lean: int, cooled: int, quiet: int) -> void:
	FcWalkRows.left_lean += lean
	FcWalkRows.quiet_lean += quiet
	FcWalkSpans.quiet_taken += quiet
	FcSettledPass.quiets += quiet
	FcSettledPass.turns += lean
	FcPlayer.head_fast += lean + quiet
	if map.mechanics != null:
		FcPlayer.mechanics_skips += lean + quiet
	FcSpreadPass.cool_ticks += cooled
	FcPlayerRow.clock_skips += cooled
	post_outcome_fast_count += lean


## A quiet turn of a run: its body's writes, then its weapon tick waits in the post lane as [method _finish_batched_player]
## leaves it. Returns the microseconds its controller took.
func _span_quiet(i: int, row: int, id: int, player: FcPlayer) -> int:
	if not _settled_pass.quiet(player, _tick, _pc_delta, _batch_pairs[i][1]) or not (player.rust_turn or player._idle_now or player._cool_now):
		# Not reached while the run's asks hold: the ordinary turn, whose head asks everything again.
		_walk_rows.unleft(player)
		_finish_batched_player(i, row, id, player, _pc_delta, _pc_hull_world, _pc_shots, _pc_fine, _pc_post_lane,
				_pc_post_from, true, row >= 0)
		return 0
	FcWalkSpans.quiet_taken += 1
	if player.rust_turn:
		_order_turn(id, player, _batch_pairs[i][0])
	else:
		_queue_post(id, player, _batch_pairs[i][0], _pc_post_from, row)
	return player.ctl_usec


## [method _finish_batched_player] for a settled row (`fc_walk_lean`): the turn moves and kills nobody,
## so its body stays where the motor left it. False changed nothing; the caller walks the whole turn.
func _walk_settled(i: int, told: bool) -> bool:
	var id: int = _pc_ids[i]
	var player: FcPlayer = _players[id]
	if player._settled_tick != _tick:
		return false
	var t_ctl := Time.get_ticks_usec()
	var fire: GSWeaponCommand = _batch_pairs[i][1]
	if not _settled_pass.take(player, _tick, _pc_delta, fire, _spread_pass):
		return false
	FcFrameProbe.add(&"p_controller", t_ctl - player.ctl_usec)
	_post_unprotected(id, player)
	_hull_grid.turned(_pc_hull_world, id, player, player.controller.state.position, not told, true)
	return true


## The second half of one player's batched tick: the motor's answer, the rest of the player's tick and what it did.
## [param pair_index]: the row's commands in _batch_pairs. [param ended]: the controller's half already ran (`sv_native_players`), [param told_in] the motor batch's answer.
func _finish_batched_player(pair_index: int, row: int, id: int, player: FcPlayer, delta: float, hull_world: Object, shots: Array[GSShot],
		fine: bool, post_lane: bool, post_from: GSFpsMotorBatch, ended: bool = false, told_in: bool = false) -> void:
	var controller := player.controller
	# The state object is the controller's for life: read once here, not at each position read below.
	var state := controller.state
	var t_fine := Time.get_ticks_usec() if fine else 0
	var t_post := 0
	var move: GSFpsCommand = _batch_pairs[pair_index][0]
	var fire: GSWeaponCommand = _batch_pairs[pair_index][1]
	var told := told_in
	var t_ctl := Time.get_ticks_usec()
	if row >= 0 and not ended:
		if controller.has_external_velocity():
			FcHullGrid.batch_faults += 1
		var runs0 := _motor_batch.runs
		told = _motor_batch.finish(row)
		if fine:
			# c_finish split: the row that ran the batch's native call (c_fin_run) or only took its answer (c_fin_apply).
			FcFrameProbe.add(&"c_fin_run" if _motor_batch.runs != runs0 else &"c_fin_apply", t_ctl)
			t_fine = FcFrameProbe.lap(&"c_finish", t_ctl)
		controller.end_tick(_tick, player.body_d)
		if fine:
			FcFrameProbe.lap(&"c_end", t_fine)
	if _head_due or _lanes_due:
		_run_roster_passes(fine)
	var rested := state.position
	FcFrameProbe.add(&"p_controller", t_ctl - player.ctl_usec)
	var outcome: GSWeaponOutcome = null
	# The laps here are skipped outside a recording ([param fine] is FcFrameProbe.fine), not called to return 0.
	var t_h := Time.get_ticks_usec() if fine else 0
	var settled := post_lane and row >= 0 and player._settled_tick == _tick and _settled_pass.take(player, _tick, delta, fire, _spread_pass)
	var head := settled
	if not settled:
		var quiet := player._quiet_tick == _tick and _settled_pass.quiet(player, _tick, delta, fire)
		head = (player._idle_now or player._cool_now) if quiet else player.tick_post_head(_tick, delta, fire)
	if fine:
		t_h = FcFrameProbe.lap(&"pb_head", t_h)
	if settled:
		_post_unprotected(id, player)
		if FcWeaponCensus.on: FcFrameProbe.count(&"wc_posted")
	elif player.rust_turn:
		_order_turn(id, player, move)
	elif not head:
		_settled_pass.clean = false
		if FcWeaponCensus.on: FcWeaponCensus.active(player)
		# A weapon tick that does more than idle can reach other players: the waiting idle ones tick first, in order.
		_flush_posts(shots)
		outcome = player.tick_weapons(_tick)
	elif post_lane:
		_queue_post(id, player, move, post_from, row)
		if fine:
			FcFrameProbe.lap(&"pb_postin", t_h)
		if FcWeaponCensus.on: FcFrameProbe.count(&"wc_posted")
	else:
		outcome = _idle_alone(player)
	if fine:
		FcFrameProbe.add(&"pl_sim", t_fine)
		t_fine = Time.get_ticks_usec()
		t_post = t_fine
	if player._post_moved or _surf_after or demo_stats != null:
		_settled_pass.clean = false
	if _surf_after:
		surf_rides.after(id, player, move, _tick)
	if fine:
		t_fine = FcFrameProbe.lap(&"po_surf", t_fine)
	var feet := state.position
	var alive := player.health.alive
	_hull_grid.turned(hull_world, id, player, feet, not told or feet != rested, alive)
	if row >= 0 and (feet != rested or not alive):
		_motor_batch.moved_after(row)
	if fine:
		t_fine = FcFrameProbe.lap(&"po_hullw", t_fine)
	if demo_stats != null:
		_demo_after(id, player, move, fire, shots)
	if outcome != null:
		_post_outcome(id, player, move, outcome, shots)
	if fine:
		FcFrameProbe.lap(&"po_out", t_fine)
		FcFrameProbe.add(&"pl_post", t_post)


## [param player]'s idle weapon tick outside the post lane.
func _idle_alone(player: FcPlayer) -> GSWeaponOutcome:
	if FcWeaponCensus.on: FcFrameProbe.count(&"wc_idle_alone")
	var still := player._idle_row()
	return player.tick_idle_row(player._posture_row, still)


## The demo's part of [param player]'s tick. Its meddler may hurt or move anyone: the waiting weapon ticks come first, as
## one by one. FcDemoStats only reads a human's tick while it records; for anyone else the idle ticks stay one gs-sim call.
func _demo_after(id: int, player: FcPlayer, move: GSFpsCommand, fire: GSWeaponCommand, shots: Array[GSShot]) -> void:
	if not _demo_gated or demo_stats.after_reads(player):
		_flush_posts(shots)
	demo_stats.after(id, player, move, fire, _tick)


## The roster-wide native passes of this tick, once each: the post-head pass and the weapon lanes.
func _run_roster_passes(fine: bool) -> void:
	if FcWalkRows.rests_ready():
		# The first player may rest: the passes read what the motor answered for the others.
		_motor_batch.run_ahead()
	if _lanes_due:
		var t_lp := Time.get_ticks_usec() if fine else 0
		_spread_pass.begin(_native_tick.state)
		var told := _head_due and _pc_spans_set and _walk_rows.run(_tick, _head_ids, _players, _batch_rows, _batch_pairs,
				_native_tick.state, _lane_pass, _settled_pass, _volume_pre, _spread_pass.on, _motor_batch)
		if not told:
			_lane_pass.run(_tick, _head_ids, _players, _batch_rows, _batch_pairs, _native_tick.state)
		# Before the head pass, which leaves the settled players out.
		if _head_due and not told:
			_settled_pass.run(_tick, _head_ids, _players, _batch_rows, _batch_pairs, _native_tick.state, _spread_pass.on)
		_lanes_due = false
		if fine:
			FcFrameProbe.lap(&"pb_lane_pass", t_lp)
	if _head_due and _rust_tick.guns.armed:
		if not (_pc_spans_set and _walk_rows.run(_tick, _head_ids, _players, _batch_rows, _batch_pairs, _native_tick.state,
				_lane_pass, _settled_pass, _volume_pre, false, _motor_batch, _ctl_batch.rows)):
			_settled_pass.run(_tick, _head_ids, _players, _batch_rows, _batch_pairs, _native_tick.state, false)
	if _head_due:
		if demo_stats != null:
			var whole := demo_stats.whole_turns() if _demo_gated else FcDemoSource.WHOLE_ALL
			if whole != FcDemoSource.WHOLE_NONE:
				_keep_whole(whole == FcDemoSource.WHOLE_ALL)
		# After the first finish the motor batch's native run has answered every row: the post-head pass for all.
		_head_due = false
		var t_hp := Time.get_ticks_usec() if fine else 0
		_head_pass.run(_tick, _head_ids, _players, _batch_rows, _native_tick.native, _reads.ready())
		if fine:
			FcFrameProbe.lap(&"pb_head_pass", t_hp)


## The players the play statistics read this tick, or [param all], walk their whole turn, which ends in [method _demo_after].
func _keep_whole(all: bool) -> void:
	for id in _head_ids:
		var player: FcPlayer = _players[id]
		if all or demo_stats.after_reads(player):
			player._settled_tick = -1
			player._quiet_tick = -1


## GSSimWorld takes this player's weapon turn after the loop; [method _finish_rust_tick] posts what came of it.
func _order_turn(id: int, player: FcPlayer, move: GSFpsCommand) -> void:
	_rust_tick.guns.order(id, player, move)
	if not player.health.is_protected(_tick):
		_post_unprotected(id, player)

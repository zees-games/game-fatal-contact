@tool
extends "fc_game_input.gd"

## The batched loop's native players call (`sv_native_players`: gs-player-controller's one call for every live
## player's pre, motor and post rows); and the second half of each batched player's tick; split out of fc_game_tick.gd for file size.


## gs-player-controller's level whose batched call takes rows the game filled ([code]tick_filled[/code]).
const FILL_LEVEL := 60
const FcPlayerRow := preload("fc_player_row.gd")
const FcWalkRows := preload("fc_walk_rows.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcWalkHeld := preload("fc_walk_held.gd")


## Whether `sv_native_players` has gs-player-controller's batched call (made once; FcNativeTick says loudly when not).
func _players_call_ready() -> bool:
	if not _ctl_tried:
		_ctl_tried = true
		_ctl_batch = FcNativeTick.make_players()
		if _ctl_batch != null and GSAddonApi.build_level("gs_player_controller") < FILL_LEVEL:
			push_error("FcGame: sv_native_players needs gs_player_controller level %d (tick_filled); the batched loop runs without it" % FILL_LEVEL)  # perf-lint: allow string_build once, when the call is first made
			_ctl_batch = null
		if _ctl_batch != null:
			_ctl_controllers = _ctl_batch.controllers
			_pc_live_fn = _pc_live
			_pc_input_fn = _pc_input
			_pc_post_fn = _pc_post
			_pc_span_fn = _pc_span
			_pc_span_post_fn = _pc_span_post
	return _ctl_batch != null


## The batched loop's two passes as one gs-player-controller call (`sv_native_players`) in the same order: the rows filled before the
## controller, [method _pc_live] before a row finishes, [method _pc_post] after it. [param fine]: the fine probe's per-player laps
## (`pl_*`, `pp_*`, `po_*`); the controller's own laps are inside the call, under `p_controller`.
func _tick_players_call(delta: float, hull_world: Object, shots: Array[GSShot], ids: Array[int],
		knife_charge: bool, surfing: bool, rows: GSFpsTickEvents, fine: bool) -> void:
	var n := ids.size()
	var _r: Variant = _ctl_batch.resize(n)
	var fill := _roster_fill_ready(surfing)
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
	if _post_native == null:
		_post_native = FcPlayer.make_native_post()
	_pc_post_from = _motor_batch if _motor_post_row else null
	_demo_gated = FcHullGrid.demo_flush_gate and demo_stats != null
	if demo_stats != null:
		demo_stats.begin_tick()
	_pc_mark_due = FcPlayer.mechanics_native
	var spans := _spans_ready()
	if spans or _pc_spans_set:
		_pc_spans_set = spans
		_ctl_batch.span = _pc_span_fn if spans else _pc_no_span
		_ctl_batch.span_post = _pc_span_post_fn if spans else _pc_no_span
		if FcWalkRows.available():
			_ctl_batch.span_rests = spans and _rust_tick.guns.turns_on
	_pc_turns = _roster_turn.ready(_tick, delta, map, hull_world, _protect_anchor) if _rust_tick.guns.armed and _demo_leaves() and _hull_grid.files_alone() else null
	_offer_turns()
	FcPlayerPass.fill_calls += 1
	# Every row's input, then the roster's body gates and ladder wishes in one gs-sim call, then the controller batch.
	if fill != null:
		_pc_fill_native(fill)
	else:
		_pc_fill(n)
	var _motored: Variant = _ctl_batch.tick_filled(_motor_batch, _tick, rows, _pc_live_fn, _pc_post_fn)
	# The roster's activity in one call (sv_native_activity): the fill marked every row that reached the note with 0.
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


## The players call's rows where script must run between them: every row's input in one plain loop, then one gs-sim call
## ([code]GSSimServerTick.pre_states[/code] through FcPlayerPass) for the controller batch's [code]deltas[/code] (-1 leaves a row out).
func _pc_fill(n: int) -> void:
	# The game's own column, handed to the batch once at the end (_ctl_batch is untyped: gs-player-controller may be absent).
	var deltas := _pc_deltas
	if deltas.size() != n:
		var _d := deltas.resize(n)
	_player_pass.begin(n)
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
		var pair := _batched_input(id, player, _batch_pairs[i], _pc_knife, _pc_surfing, t_fine)
		if pair.is_empty():
			continue
		# Past _batched_input's activity note (only the row's -1 / not -1 is read, by the activity lane).
		_batch_rows[i] = 0
		_batch_pairs[i] = pair
		if _pc_fine:
			FcFrameProbe.add(&"pl_pre", t_fine)
		states[k] = player.controller.state._f
		player.pre_head(_tick, pair[0], rows_in, k * FcPlayerPass.HEAD)
		_pass_index[k] = i
		k += 1
	_pc_deltas = deltas
	if k > 0:
		_pc_fill_run(k)
	_ctl_batch.deltas = _pc_deltas


## gs-sim's roster fill when this tick may use it: no surf rides or activity notes to run between rows. A recording never
## turns it off: [method _pc_fill_native] is timed whole (`pl_rows`).
func _roster_fill_ready(surfing: bool) -> Object:
	if surfing or not _activity.active \
			or (not FcPlayer.lean_tick and surf_rides != null):
		return null
	return _roster_fill.ready(INPUT_KEYS)


## [method _pc_fill] by gs-sim over the players' own objects ([param fill]): script runs only for the inputs that need it.
func _pc_fill_native(fill: Object) -> void:
	FcRosterFill.calls += 1
	var t_fill := Time.get_ticks_usec() if _pc_fine or FcNativePhases.timing else 0
	var gathered: int = fill.heads(_pc_ids, _batch_pairs, null, _pc_input_fn, _keys_rest(), _tick)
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


## [method _pc_fill]'s gs-sim call over its [param k] gathered rows, and the answers written back; the answer also holds the
## volume marks [method _pc_live] would ask.
func _pc_fill_run(k: int) -> void:
	var t_run := Time.get_ticks_usec() if _pc_fine else 0
	var first: FcPlayer = _players[_pc_ids[_pass_index[0]]]
	var marks := _pc_mark_due
	var usable := marks and _volume_pre.can_mark(first._map)
	var volumes: Object = _volume_pre.volumes() if usable else null
	var all_clear := usable and volumes == null
	_player_pass.run_states(k, _tick, _pc_delta, volumes, _volume_pre.BELOW, _volume_pre.ABOVE)
	_pc_mark_due = false
	if _pc_fine:
		FcFrameProbe.lap(&"pl_rows", t_run)
	var out := _player_pass.out
	var deltas := _pc_deltas
	for j in range(k):
		var i: int = _pass_index[j]
		var player: FcPlayer = _players[_pc_ids[i]]
		var t_ctl := Time.get_ticks_usec()
		# Below zero: the controller does not tick (not started, or a far bot's body sitting this tick out); the rest still runs.
		deltas[i] = maxf(player.pre_apply(_tick, out, j * FcPlayerPass.STATES_OUT), 0.0)
		player.ctl_usec = Time.get_ticks_usec() - t_ctl
		if marks:
			player._volumes_asked_tick = _tick
			if all_clear or out[j * FcPlayerPass.STATES_OUT + 4] == 1.0:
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
	if FcPlayer.walk_lean and (row >= 0 or (_pc_spans_set and _rust_tick.guns.armed)) and not _surf_after and not FcWeaponCensus.on:
		if row >= 0 and not told and FcWalkHeld.ready() and _pc_spans_set and _rust_tick.guns.armed:
			_pc_post_held(i, row)
			return
		if _head_due:
			_run_roster_spans()
		if _pc_turns != null and _turn_taken(i, row, told):
			return
	var id: int = _pc_ids[i]
	_finish_batched_player(i, row, id, _players[id], _pc_delta, _pc_hull_world, _pc_shots, _pc_fine,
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
	if due or _pc_turns == null or not _turn_taken(i, row, false):
		var id: int = _pc_ids[i]
		_finish_batched_player(i, row, id, _players[id], _pc_delta, _pc_hull_world, _pc_shots, _pc_fine,
				_pc_post_from, true, false)
	if not due and (motor_rows.size() - i <= FcWalkHeld.least or not FcWalkHeld.waits(i, motor_rows, _motor_batch)):
		return
	_walk_held.over(i + 1, _tick)
	# Still due when the next player's motor is script's too.
	_head_due = due
	var next := FcWalkHeld.next_row(i, motor_rows)
	if next < 0 or not _motor_batch.answered(next):
		return
	_head_due = _native_tick_on and FcPostHeadPass.enabled
	if _head_due:
		FcWalkHeld.asks += 1
		_run_roster_spans()


## The roster's passes for the players whose turns are to come, and the runs their turns may be taken in, by the answers.
# hot-script: calls the native passes in order, once or twice a tick
func _run_roster_spans() -> void:
	_batch_rows = _walk_held.hide(_batch_rows, _tick)
	_run_roster_passes(_pc_fine)
	_batch_rows = _walk_held.show(_batch_rows)
	if _pc_spans_set and _rust_tick.guns.armed and _walk_rows.answered == _tick:
		_ctl_batch.span_rows = _walk_rows.spans(_tick)


## Whether gs-sim finished row [param i]'s player ([code]FcRosterTurn[/code]); false left it untouched.
# native-twin: GSSimRosterTurn.take_rest
func _turn_taken(i: int, row: int, told: bool) -> bool:
	var id: int = _pc_ids[i]
	var player: FcPlayer = _players[id]
	if player._quiet_tick == _tick:
		# Answered as a quiet turn: the head pass left it out, and his turn is a run of one.
		if not told or row < 0 or not _pc_spans_set or _pc_span(i, i + 1) <= i:
			return false
		_pc_span_post(i, i + 1)
		return true
	var rests := row < 0
	if not player.rust_turn or (not rests and player._head_tick != _tick) or (not _pc_readers.is_empty() and _pc_readers.has(i)):
		return false
	var t_ctl := Time.get_ticks_usec()
	var said := 0
	if rests:
		said = _pc_turns.take_rest(id, player, _batch_pairs[i])
	else:
		said = _pc_turns.take_headed(id, player, _batch_pairs[i], told)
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
func _offer_turns() -> void:
	_rust_tick.guns.turn_roster = _pc_turns
	if _pc_turns != null:
		_leave_grenades()
	if not FcRosterTurn.runs_ready():
		return
	if _pc_turns != null and not _pc_ids.is_empty():
		_roster_turn.reach(map, _volume_pre, _motor_batch, _players[_pc_ids[0]])
	if not _pc_active_fn.is_valid():
		_pc_active_fn = _pc_active
	var lean := _pc_turns != null and FcPlayer.walk_lean and not _surf_after and not FcWeaponCensus.on
	_ctl_batch.active = _pc_active_fn if lean else _pc_no_span


## A grenade in hand is filtered by script every tick ([code]FcGrenadeCook[/code]): its holder joins [member _pc_readers].
## A throw cooked in gs-sim's turn would never be forced out of the hand.
# native-twin: GSSimRosterGuns.throwers_of
func _leave_grenades() -> void:
	for i in _rust_tick.guns.throwers(_pc_ids, _players):
		if not _pc_readers.has(i):
			_pc_readers.append(i)


## gs-player-controller's active hook: gs-sim ends the controllers and takes the turns of the moving and fighting players
## from row [param from] on, player by player, until a row is the script's. Empty took none.
# native-twin: GSSimRosterTurn.run
func _pc_active(ticks: Object, events: GSFpsTickEvents, from: int) -> PackedInt64Array:
	if _pc_mark_due or _head_due:
		# The first row to finish runs the roster's passes, which the turns read.
		return PackedInt64Array()
	var t_run := Time.get_ticks_usec()
	var said := _roster_turn.run(ticks, _ctl_batch, _motor_batch, events, from, _pc_spans_set, _pc_readers, _players, _pc_ids, _batch_pairs)
	if said.is_empty():
		return said
	var turns := said[FcRosterTurn.TURNS]
	FcFrameProbe.add_spent(&"p_controller", Time.get_ticks_usec() - t_run + said[FcRosterTurn.SPENT])
	if _pc_fine:
		# The run covers what the rows' own laps would: the motor's finish, the controller's end and the turn.
		_pc_ret = 0
		FcFrameProbe.lap(&"c_run", t_run)
	FcPlayer.head_fast += turns
	if map.mechanics != null:
		FcPlayer.mechanics_skips += turns
	post_outcome_fast_count += said[FcRosterTurn.LET_GO]
	return said


## Whether this tick's quiet neighbours are taken together (`sv_native_walk_rows`): the hull world files the cells alone and
## nothing watches the rows one by one, as [method _pc_post]'s lean branch asks.
func _spans_ready() -> bool:
	return FcPlayer.walk_lean and FcPlayer.lean_tick and not _surf_after and not FcWeaponCensus.on \
			and _hull_grid.files_alone() and _native_tick.native != null and _rust_tick.guns.turns_on and FcWalkRows.ready()


## gs-player-controller's span hook: the row the run of quiet turns from [param from] on ends before.
func _pc_span(from: int, limit: int) -> int:
	return _walk_rows.reach(from, limit, _native_tick.native) if _walk_rows.answered == _tick else from


## What the turns [method _pc_span] took leave behind: gs-sim writes the players' own objects and filed their hulls. It stops
## at a row it does not know (hooks of its own), whose whole turn is walked here.
func _pc_span_post(from: int, to: int) -> void:
	var leave := _roster_leave.ready(_pc_delta)
	var words := _walk_rows.left(from, to)
	var gates := int(FcHullGrid.enabled) * FcRosterLeave.HULLS + int(map.mechanics != null) * FcRosterLeave.MECHANICS
	var at := 0
	while true:
		at = leave.take(_players, _pc_ids, _batch_pairs, words, from, at, _tick, _walk_rows.out, gates, _protect_anchor)
		# Ahead of the refused row, whose own turn is ordered after these.
		_rust_tick.guns.take_orders(leave.orders())
		if at < 0:
			break
		var i := from + at
		var id: int = _pc_ids[i]
		_finish_batched_player(i, _ctl_batch.rows[i], id, _players[id], _pc_delta, _pc_hull_world, _pc_shots, _pc_fine,
				_pc_post_from, true, true)
		FcRosterLeave.refused += 1
		at += 1
	var told: PackedInt64Array = leave.tallies()
	var quiet := told[FcRosterLeave.QUIETS]
	FcWalkRows.quiet_lean += quiet - told[FcRosterLeave.FIRSTS]
	FcPlayer.head_fast += quiet
	if map.mechanics != null:
		FcPlayer.mechanics_skips += quiet
	FcRosterLeave.taken += quiet
	post_outcome_fast_count += told[FcRosterLeave.UNPROTECTED]
	FcFrameProbe.add_spent(&"p_controller", told[FcRosterLeave.SPENT])


## The second half of one player's batched tick: the motor's answer, the rest of the player's tick and what it did.
## [param pair_index]: the row's commands in _batch_pairs. [param ended]: the controller's half already ran (`sv_native_players`), [param told_in] the motor batch's answer.
func _finish_batched_player(pair_index: int, row: int, id: int, player: FcPlayer, delta: float, hull_world: Object, shots: Array[GSShot],
		fine: bool, post_from: GSFpsMotorBatch, ended: bool = false, told_in: bool = false) -> void:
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
	if _head_due:
		_run_roster_passes(fine)
	var rested := state.position
	FcFrameProbe.add(&"p_controller", t_ctl - player.ctl_usec)
	var outcome: GSWeaponOutcome = null
	# The laps here are skipped outside a recording ([param fine] is FcFrameProbe.fine), not called to return 0.
	var t_h := Time.get_ticks_usec() if fine else 0
	if player._quiet_tick == _tick:
		# Answered as a quiet turn and walked whole after all.
		player._quiet_tick = -1
		_walk_rows.unleft(player)
	var head := player.tick_post_head(_tick, delta, fire)
	if fine:
		t_h = FcFrameProbe.lap(&"pb_head", t_h)
	if player.rust_turn:
		_order_turn(id, player, move)
	elif not head:
		if FcWeaponCensus.on: FcWeaponCensus.active(player)
		# A weapon tick that does more than idle can reach other players: the waiting idle ones tick first, in order.
		_flush_posts(shots)
		outcome = player.tick_weapons(_tick)
	else:
		_queue_post(id, player, move, post_from, row)
		if fine:
			FcFrameProbe.lap(&"pb_postin", t_h)
		if FcWeaponCensus.on: FcFrameProbe.count(&"wc_posted")
	if fine:
		FcFrameProbe.add(&"pl_sim", t_fine)
		t_fine = Time.get_ticks_usec()
		t_post = t_fine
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


## The demo's part of [param player]'s tick. Its meddler may hurt or move anyone: the waiting weapon ticks come first, as
## one by one. FcDemoStats only reads a human's tick while it records; for anyone else the idle ticks stay one gs-sim call.
func _demo_after(id: int, player: FcPlayer, move: GSFpsCommand, fire: GSWeaponCommand, shots: Array[GSShot]) -> void:
	if not _demo_gated or demo_stats.after_reads(player):
		_flush_posts(shots)
	demo_stats.after(id, player, move, fire, _tick)


## The roster-wide native passes of this tick, once each: the post-head pass and the weapon lanes.
func _run_roster_passes(fine: bool) -> void:
	if FcWalkRows.available():
		# The first player may rest: the passes read what the motor answered for the others.
		_motor_batch.run_ahead()
	if _head_due and _rust_tick.guns.armed and _pc_spans_set:
		_walk_rows.run(_tick, _head_ids, _players, _batch_rows, _batch_pairs, _native_tick.state, _volume_pre, _ctl_batch.rows)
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
			player._quiet_tick = -1


## GSSimWorld takes this player's weapon turn after the loop; [method _finish_rust_tick] posts what came of it.
func _order_turn(id: int, player: FcPlayer, move: GSFpsCommand) -> void:
	_rust_tick.guns.order(id, player, move)
	if not player.health.is_protected(_tick):
		_post_unprotected(id, player)

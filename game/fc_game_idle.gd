@tool
extends "fc_game_loadouts.gd"

const FcWeaponCensus := preload("fc_weapon_census.gd")

## Outcomes posted by [method _post_outcome]'s fast and full paths since the process started (a test reads the shares).
static var post_outcome_fast_count := 0
static var post_outcome_full_count := 0
static var post_outcome_shots := 0

## The tick's posture flush (the waiting idle players' rows and their weapon outcomes in roster order) and the idle
## weapons' native batch ([member FcPlayer.weapon_idle_batch]); split out of fc_game_tick.gd for file size.


## Whether gs-sim's [code]GSSimWeaponIdleBatch[/code] is there (made once). [code]MODULES.get[/code], never
## [code]MODULES[key][/code]: a constant index is folded at compile time, so a gs-sim without the key failed the whole
## fc_game chain to parse ("Could not resolve class fc_game_setup.gd") instead of falling back.
func _idle_batch_ready() -> bool:
	if _idle_batch == null and GSSim.has(&"weapon_idle"):
		_idle_batch = ClassDB.instantiate(GSSim.MODULES.get(&"weapon_idle", &""))  # perf-lint: allow dynamic_call made once; MODULES.get keeps an older gs-sim parsing
	return _idle_batch != null


## Each waiting player's weapon tick with the native idle calls in one gs-sim run: each rig ticks around its deferred
## call (or alone, when it cannot join), the batch runs, the entries it declined tick in script. Returns the outcomes
## in roster order (the caller clears them). The batch only touches weapon state nothing reads in between.
func _idle_batch_ticks(out: PackedFloat64Array, count: int) -> Array[GSWeaponOutcome]:
	_idle_entries.clear()
	_idle_owners.clear()
	_idle_outs.resize(count)
	FcPlayer.join_usec = 0
	for k in range(count):
		var player: FcPlayer = _post_players[k]
		var size := _idle_entries.size()
		var outcome := player.tick_idle_batch(_idle_entries, k)
		if outcome == null:
			if FcWeaponCensus.on:
				FcWeaponCensus.not_joined(player)
			var at := k * 10
			outcome = player.tick_idle_row(out.slice(at, at + 10), out[at + 9] != 0.0)
		elif _idle_entries.size() > size:
			_idle_owners.append(player)
			player.state_row.idled(_tick)
		_idle_outs[k] = outcome
	if FcPlayer.join_usec > 0:
		FcFrameProbe.add_spent(&"p_weapons", FcPlayer.join_usec)
	if not _idle_owners.is_empty():
		var t_wp := Time.get_ticks_usec()
		var declined: PackedInt32Array = _idle_batch.call(&"run", _idle_entries, out, 10)
		for e in declined:
			_idle_owners[e].weapons.idle_batch_declined()
		FcFrameProbe.add(&"p_weapons", t_wp)
		if FcWeaponCensus.on:
			FcFrameProbe.add(&"pwx_batch_run", t_wp)
			FcFrameProbe.count(&"wc_joined", _idle_owners.size())
			FcFrameProbe.count(&"wc_declined", declined.size())
	return _idle_outs


## What a player's weapon tick did, in roster order: its shots, its protection and the horde's and rockets' share. With [member
## FcPlayer.post_outcome_fast] an empty outcome of an unprotected player does only what the full path would: its protection record cleared ([method
## _note_protected_action]'s first branch); no shots to add, no fire for the horde, nothing for the rockets.
func _post_outcome(id: int, player: FcPlayer, move: GSFpsCommand, outcome: GSWeaponOutcome, shots: Array[GSShot]) -> void:
	if FcPlayer.post_outcome_fast and not shot_debug and outcome.shots.is_empty() and outcome.spawns.is_empty() \
			and not player.health.is_protected(_tick):
		if not _protect_anchor.is_empty():
			_protect_anchor.erase(id)
		player.protected_view = false
		post_outcome_fast_count += 1
		return
	post_outcome_full_count += 1
	post_outcome_shots += outcome.shots.size()
	shots.append_array(outcome.shots)
	if shot_debug:
		_debug_fire(id, player, outcome)
	_note_protected_action(id, player, move, not outcome.shots.is_empty())
	if horde != null and (not outcome.shots.is_empty() or not outcome.spawns.is_empty()):
		horde.note_fire(id, player.controller.state.position)
	if projectiles != null:
		projectiles.accept(outcome)


## The waiting idle players' posture rows in one gs-sim call, then each one's weapon tick and outcome in roster order.
func _flush_posts(shots: Array[GSShot]) -> void:
	for left in _spread_pass.flush(_tick, _players):
		# Unprotected and idle, so its outcome is empty and was posted when it was taken.
		var still := left._idle_row()
		var _o := left.tick_idle_row(left._posture_row, still)
	var count := _post_count
	if count == 0:
		return
	FcHullGrid.post_flushes += 1
	if FcWeaponCensus.on: FcFrameProbe.count(&"wc_flush")
	var input := _post_in if _post_in.size() == count * 10 else _post_in.slice(0, count * 10)
	var t_rows := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var out: PackedFloat64Array = _post_native.run_rows(input)
	if t_rows != 0: FcFrameProbe.lap(&"tf_rows", t_rows)
	if FcPlayer.weapon_idle_batch and _idle_batch_ready():
		_flush_idle_batch(out, count, shots)
	else:
		for k in range(count):
			var player: FcPlayer = _post_players[k]
			var at := k * 10
			var outcome := player.tick_idle_row(out.slice(at, at + 10), out[at + 9] != 0.0)
			_post_outcome(_post_ids[k], player, _post_moves[k], outcome, shots)
	_post_count = 0
	if not FcPlayer.post_rows_lean:
		_post_players.clear()
		_post_ids.clear()
		_post_moves.clear()


## [method _flush_posts] with the weapons' native idle calls batched ([method _idle_batch_ticks]); the outcomes are
## posted in roster order as before.
func _flush_idle_batch(out: PackedFloat64Array, count: int, shots: Array[GSShot]) -> void:
	var outs := _idle_batch_ticks(out, count)
	var t_post := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	if FcPlayer.post_rows_lean and FcPlayer.post_outcome_fast and not shot_debug:
		_scatter_idle(outs, count, shots)
	else:
		for k in range(count):
			_post_outcome(_post_ids[k], _post_players[k], _post_moves[k], outs[k], shots)
	if t_post != 0: FcFrameProbe.lap(&"tf_post", t_post)
	outs.fill(null)


## [method _post_outcome] over the flush's outcomes with its fast path in the loop ([member FcPlayer.post_rows_lean]): an
## idle row (its rig's shared empty outcome) of an unprotected player only clears its protection record, with no call;
## any other row takes [method _post_outcome]. Bit for bit with the per-row post (headless_post_outcome_parity).
func _scatter_idle(outs: Array[GSWeaponOutcome], count: int, shots: Array[GSShot]) -> void:
	var reads := _reads.ready()
	if reads != null:
		var rest: PackedInt32Array = reads.settle(outs, _post_players, _post_ids, count, _tick, _protect_anchor)
		post_outcome_fast_count += count - rest.size()
		for k in rest:
			_post_outcome(_post_ids[k], _post_players[k], _post_moves[k], outs[k], shots)
		return
	var anchors := not _protect_anchor.is_empty()
	var tick := _tick
	var settled := 0
	for k in range(count):
		var outcome := outs[k]
		var player := _post_players[k]
		var health := player.health
		if outcome.shots.is_empty() and outcome.spawns.is_empty() and not health.invulnerable \
				and tick > health.invulnerable_until_tick:
			if anchors:
				_protect_anchor.erase(_post_ids[k])
			player.protected_view = false
			settled += 1
		else:
			_post_outcome(_post_ids[k], player, _post_moves[k], outcome, shots)
	post_outcome_fast_count += settled
## [member shot_debug]'s "fire refused" line: a human's trigger went down on a simulated command and no shot came out,
## with why the weapon said no. The server-side half of a tap the client drew and the server never traced.
func _debug_fire(id: int, player: FcPlayer, outcome: GSWeaponOutcome) -> void:
	if not is_authority:
		return
	var pair: Array = _debug_commands.get(id, [])  # perf-lint: allow all sv_shot_debug tooling, off by default
	if pair.size() < 3:
		return
	var fire: GSWeaponCommand = pair[1]
	var held := fire != null and fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK)
	var was := bool(_debug_fire_held.get(id, false))
	_debug_fire_held[id] = held
	if not held or was or not outcome.shots.is_empty():
		return
	var arsenal := player.arsenal
	var def: GSWeaponDef = arsenal.current_def() if arsenal != null else null
	var before: Object = player.weapons.get(&"_previous_command") if player.weapons != null else null
	GSLog.warn(CHANNEL, "shot debug fire refused", {"by": id, "tick": _tick, "why": outcome.refusal,
		"weapon": def.id if def != null else &"", "ready": arsenal.is_ready() if arsenal != null else false,
		"next_use": arsenal._next_use_tick if arsenal != null else -1, "buffer_until": arsenal._buffer_until if arsenal != null else -1,
		"switch_done": arsenal._switch_done_tick if arsenal != null else -1, "reload_done": arsenal._reload_done_tick if arsenal != null else -1,
		"uses": arsenal._use_index if arsenal != null else -1, "had": before.get(&"buttons") if before != null else -1,
		"lane": Array(arsenal.lane_row) if arsenal != null else [], "lag": float(pair[2])})


## After the players' turns: what GSSimWorld takes for the whole roster (sv_rust_tick), and what came of the weapon turns.
func _finish_rust_tick(delta: float, shots: Array[GSShot], commands: Dictionary) -> void:  # perf-lint: allow untyped_array the tick's own command table
	_rust_tick.flush(_roster_ids, _roster, delta, _tick, commands)
	var guns := _rust_tick.guns
	for i in range(guns.post_ids.size()):
		var id := guns.post_ids[i]
		_post_outcome(id, _players[id], guns.post_moves[i], guns.post_outcomes[i], shots)
	guns.post_ids.clear()
	guns.shots.offer(shots)


## [param player]'s idle weapon tick queued for the post lane's one gs-sim call: its inputs at the next ten slots of the lane's row.
## With [member FcPlayer.post_rows_lean] the row arrays keep their size across ticks (written in place, grown only past
## the largest flush), without it they are appended to and cleared each flush.
# hot-script: writes one player's row for the post lane's single gs-sim call
func _queue_post(id: int, player: FcPlayer, move: GSFpsCommand, post_from: GSFpsMotorBatch, row: int) -> void:
	if row >= 0 and _spread_pass.on and _spread_pass.take(player, _tick):
		_post_unprotected(id, player)
		return
	var k := _post_count
	_post_count = k + 1
	if FcPlayer.post_rows_lean:
		if _post_players.size() <= k:
			_post_players.resize(k + 1)
			_post_ids.resize(k + 1)
			_post_moves.resize(k + 1)
			_post_in.resize((k + 1) * 10)
		player.post_input(_post_in, k * 10, post_from, row)
		_post_players[k] = player
		_post_ids[k] = id
		_post_moves[k] = move
		return
	if _post_players.size() != k:
		# Left at their largest size by the lean lane (cvar changed between flushes).
		_post_players.resize(k)
		_post_ids.resize(k)
		_post_moves.resize(k)
	if _post_in.size() < (k + 1) * 10:
		_post_in.resize((k + 1) * 10)
	player.post_input(_post_in, k * 10, post_from, row)
	_post_players.append(player)
	_post_ids.append(id)
	_post_moves.append(move)


## What [method _post_outcome]'s fast path does for an idle row.
# hot-script: three script fields of a player who just lost spawn protection's view, no arithmetic
func _post_unprotected(id: int, player: FcPlayer) -> void:
	if not _protect_anchor.is_empty():
		_protect_anchor.erase(id)
	player.protected_view = false
	post_outcome_fast_count += 1

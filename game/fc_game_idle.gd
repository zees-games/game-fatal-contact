@tool
extends "fc_game_loadouts.gd"

const FcWeaponCensus := preload("fc_weapon_census.gd")

## Outcomes posted by [method _post_outcome]'s fast and full paths since the process started (a test reads the shares).
static var post_outcome_fast_count := 0
static var post_outcome_full_count := 0
static var post_outcome_shots := 0

## The tick's posture flush (the waiting idle players' rows and their weapon outcomes in roster order), what each weapon
## outcome does to its player, and the idle weapons' step: gs-sim's `GSSimFcPosts` ([member _posts]) runs all of it.


## What a player's weapon tick did: its shots, its protection and the horde's and rockets' share. With [member
## FcPlayer.post_outcome_fast] an empty outcome of an unprotected player only clears its protection record. A class that
## overrides this is asked for every outcome.
func _post_outcome(id: int, player: FcPlayer, move: GSFpsCommand, outcome: GSWeaponOutcome, shots: Array[GSShot]) -> void:
	_count_posts(_posts.post(self, id, player, move, outcome, shots, FcPlayer.post_outcome_fast))


func _count_posts(posted: PackedInt64Array) -> void:
	post_outcome_fast_count += posted[0]
	post_outcome_full_count += posted[1]
	post_outcome_shots += posted[2]


## The waiting idle players' posture rows, each one's weapon tick, then the outcomes in roster order, in one gs-sim call.
func _flush_posts(shots: Array[GSShot]) -> void:
	if _posts.waiting() == 0:
		return
	FcHullGrid.post_flushes += 1
	var posted: PackedInt64Array = _posts.flush(self, _post_native, shots, FcPlayer.post_outcome_fast)
	_count_posts(posted)
	FcFrameProbe.add_spent(&"p_weapons", posted[6])
	if FcFrameProbe.fine:
		var now := Time.get_ticks_usec()
		FcFrameProbe.lap(&"tf_rows", now - posted[5])
		FcFrameProbe.lap(&"tf_post", now - posted[7])
	if FcWeaponCensus.on:
		FcFrameProbe.count(&"wc_flush")
		FcFrameProbe.add_spent(&"pwx_batch_run", posted[6])
		FcFrameProbe.count(&"wc_joined", posted[3] - posted[4])
		FcFrameProbe.count(&"wc_declined", posted[4])
		for player: FcPlayer in _posts.turned_down():
			FcWeaponCensus.not_joined(player)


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
	_count_posts(_posts.post_all(self, guns.post_ids, _players, guns.post_moves, guns.post_outcomes, shots, FcPlayer.post_outcome_fast))
	guns.post_ids.clear()
	guns.shots.offer(shots)


## [param player]'s idle weapon tick queued for [method _flush_posts].
func _queue_post(id: int, player: FcPlayer, move: GSFpsCommand, post_from: GSFpsMotorBatch, row: int) -> void:
	_posts.queue(id, player, move, post_from, row)


## What [method _post_outcome]'s fast path does for an idle row.
func _post_unprotected(id: int, player: FcPlayer) -> void:
	_posts.unprotected(self, id, player)
	post_outcome_fast_count += 1

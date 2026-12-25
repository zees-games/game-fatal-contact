extends RefCounted

## The living players as the horde reads them three times a tick (cvar sv_native_horde): whom the monsters perceive, where the
## party stood and what the wave director is told. [code]GSSimLivingPlayers[/code] reads all of it off the players' native rows.
## Every method answers false when it cannot, and `fc_horde.gd` then walks the players.

const FcSideLoops := preload("fc_side_loops.gd")
const FcPlayerBody := preload("fc_player_sim.gd")

## A chest's height over the feet, and how a player is heard: silent below the first m/s, else from the second to the third
## metres as the speed goes to the fourth, times the last when ducking. `FcHorde._rebuild_candidates` has the same numbers.
const RAISE := 0.9
const STILL := 0.5
const QUIET := 4.0
const LOUD := 18.0
const FULL := 9.0
const DUCKED := 0.4

## Ticks that took their players from the rows, for the parity suite.
var used := 0
## The game whose players the rows are of: a row a script wrote after the motor batch (a respawn) is pushed from its state.
var game: Object = null
var _living: Object = null
var _asked := false


## Reads who lives, and where, for this tick. False sends the caller to its own walk.
func note(table: Object) -> bool:
	if not FcSideLoops.horde or table == null or not FcSideLoops.rows_marked():
		return false
	if not _asked:
		_asked = true
		_living = FcSideLoops.create(true, &"GSSimLivingPlayers")
		if _living != null:
			_living.configure(RAISE, STILL, QUIET, LOUD, FULL, DUCKED)
	return _living != null and (_living.note(table) or (_push_stale() and _living.note(table)))


## Rewrites the motor rows of the living players whose state changed since the batch ran. False when there was none.
func _push_stale() -> bool:
	if game == null:
		return false
	var pushed := false
	for p: FcPlayerBody in game.call(&"players"):  # perf-lint: allow dynamic_call only on a tick the rows were refused
		var state := p.controller.state
		var motor := p.controller.motor
		if p.is_alive() and state.batch_dirty and motor.batch_slot >= 0 and motor.batch_slot_state == state:
			motor.batch_slot_owner.slot_push(motor.batch_slot, state._f)
			state.batch_dirty = false
			motor.batch_slot_position = state.position
			motor.batch_slot_velocity = state.velocity
			pushed = true
	return pushed


## Hands the players of the last [method note] to [param spawner] as what its monsters may perceive.
func perceive(spawner: GSNpcSpawner) -> bool:
	if not spawner.has_method(&"set_candidate_rows"):  # an older pinned gs-npc
		return false
	spawner.call(&"set_candidate_rows", _living.names(), _living.raised(), _living.loudness(), &"player")  # perf-lint: allow dynamic_call once a tick; the pinned gs-npc may be older
	used += 1
	return true


## Where the players of the last [method note] stood.
func feet() -> PackedVector3Array:
	return _living.positions()


## Tells [param director] of every player living now: the monsters' tick may have hurt or killed some since [method perceive].
func report(director: GSNpcDirector, table: Object) -> bool:
	if not director.has_method(&"report_rows") or not note(table):  # an older pinned gs-npc-ai-director
		return false
	director.call(&"report_rows", _living.names(), _living.positions(), _living.health())  # perf-lint: allow dynamic_call once a tick; the pinned director may be older
	return true

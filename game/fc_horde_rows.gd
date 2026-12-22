extends RefCounted

## The living players as the horde reads them three times a tick (cvar sv_native_horde): whom the monsters perceive, where the
## party stood and what the wave director is told. [code]GSSimLivingPlayers[/code] reads all of it off the players' native rows.
## Every method answers false when it cannot, and `fc_horde.gd` then walks the players.

const FcSideLoops := preload("fc_side_loops.gd")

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
	return _living != null and _living.note(table)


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

extends RefCounted
## Runs of settled players in the batched walk (cvar sv_native_walk, docs/native-server-tick.md): gs-player-controller's batch
## offers neighbouring rows together and one [code]GSSimServerTick.walk_span[/code] call decides how many of them are taken and
## files their hulls, so no hook runs per row. What a settled turn leaves on the player's own objects stays script
## ([method FcSettledPass.leave]). [code]headless_settled_parity[/code] holds it to the row by row walk.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcSettledPass := preload("fc_settled_pass.gd")
## gs-player-controller's level whose batch takes [code]span[/code].
const BATCH_LEVEL := 71
const TICK_CLASS := &"GSSimServerTick"
## `GSSimServerTick`'s level with `walk_span`.
const TICK_API := 10

## cvar sv_native_walk: 1 takes neighbouring settled turns together, 0 walks row by row.
static var enabled := true
static var _checked := false
static var _ok := false
## Players taken in spans, for the parity suite.
static var taken: int = 0

## One byte per roster row: 1 where a settled player has a settled neighbour.
var rows := PackedByteArray()


static func available() -> bool:
	if not _checked:
		_checked = true
		var api: int = ClassDB.class_get_integer_constant(TICK_CLASS, &"API") if ClassDB.class_exists(TICK_CLASS) else 0
		var level := GSAddonApi.build_level("gs_player_controller")
		_ok = api >= TICK_API and level >= BATCH_LEVEL
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_walk needs %s API %d (have %d) and gs_player_controller level %d (have %d); settled players are walked row by row" % [TICK_CLASS, TICK_API, api, BATCH_LEVEL, level])
	return _ok


## Marks the rows of [param ids] settled at [param tick] beside another such row; false when there is none.
func mark(tick: int, ids: Array[int], players: Dictionary) -> bool:
	var n := ids.size()
	if rows.size() != n:
		var _r := rows.resize(n)
	rows.fill(0)
	var any := false
	var before := false
	for i in range(n):
		var settled: bool = (players[ids[i]] as FcPlayerBody)._settled_tick == tick
		if settled and before:
			rows[i - 1] = 1
			rows[i] = 1
			any = true
		before = settled
	return any


## Where the run of settled turns from row [param from] on ends, before [param limit]: [param from] when it takes none.
## [param native]: the `GSSimServerTick`. [param pairs]: each row's commands.
func reach(from: int, limit: int, tick: int, ids: Array[int], players: Dictionary, pairs: Array, settled: FcSettledPass, native: Object) -> int:
	var first := -1
	var count := 0
	for i in range(from, limit):
		var ask := settled.ask_of(players[ids[i]], tick, pairs[i][1])
		if ask < 0 or (count > 0 and ask != first + count):
			break
		if count == 0:
			first = ask
		count += 1
	if count == 0:
		return from
	var took: int = native.walk_span(first, count, settled.hulls)
	taken += took
	return from + took

extends RefCounted
## Runs of settled players in the batched walk (cvar sv_native_walk, docs/native-server-tick.md): gs-player-controller's batch
## offers neighbouring rows together and one [code]GSSimServerTick.walk_span[/code] call decides how many of them are taken and
## files their hulls, so no hook runs per row. What a settled turn leaves on the player's own objects stays script
## ([method FcSettledPass.leave]). With sv_native_walk_quiet a run also goes through players whose body is quiet and whose
## weapon only idles or cools ([method FcSettledPass.quiet_ask_of]): [code]walk_turns[/code]. [code]headless_settled_parity[/code] holds it to the row by row walk.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcSettledPass := preload("fc_settled_pass.gd")
## gs-player-controller's level whose batch takes [code]span[/code].
const BATCH_LEVEL := 71
const TICK_CLASS := &"GSSimServerTick"
## `GSSimServerTick`'s level with `walk_span`.
const TICK_API := 10
## The level with `walk_turns`.
const QUIET_API := 11

## cvar sv_native_walk: 1 takes neighbouring settled turns together, 0 walks row by row.
static var enabled := true
## cvar sv_native_walk_quiet: 1 takes quiet turns in the same runs, 0 ends a run at them.
static var quiet_enabled := true
static var _checked := false
static var _ok := false
static var _quiet_ok := false
## Players taken in spans, for the parity suite.
static var taken: int = 0
## The quiet ones among [member taken].
static var quiet_taken: int = 0

## One byte per roster row: 1 where a player whose turn may be taken in a run has such a neighbour.
var rows := PackedByteArray()
var _quiet := false


static func available() -> bool:
	if not _checked:
		_checked = true
		var api: int = ClassDB.class_get_integer_constant(TICK_CLASS, &"API") if ClassDB.class_exists(TICK_CLASS) else 0
		var level := GSAddonApi.build_level("gs_player_controller")
		_ok = api >= TICK_API and level >= BATCH_LEVEL
		_quiet_ok = _ok and api >= QUIET_API
		if _ok and not _quiet_ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_walk_quiet needs %s API %d (have %d); quiet players are walked row by row" % [TICK_CLASS, QUIET_API, api])
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_walk needs %s API %d (have %d) and gs_player_controller level %d (have %d); settled players are walked row by row" % [TICK_CLASS, TICK_API, api, BATCH_LEVEL, level])
	return _ok


## Whether quiet turns are taken in runs too; asked past [method available].
static func quiet_ready() -> bool:
	return quiet_enabled and _quiet_ok


## Marks the rows of [param ids] settled (or quiet, [method quiet_ready]) at [param tick] beside another such row; false
## when there is none.
func mark(tick: int, ids: Array[int], players: Dictionary) -> bool:
	var n := ids.size()
	if rows.size() != n:
		var _r := rows.resize(n)
	rows.fill(0)
	_quiet = quiet_ready()
	var any := false
	var before := false
	for i in range(n):
		var player: FcPlayerBody = players[ids[i]]
		var settled := player._settled_tick == tick or (_quiet and player._quiet_tick == tick)
		if settled and before:
			rows[i - 1] = 1
			rows[i] = 1
			any = true
		before = settled
	return any


## Where the run of settled and quiet turns from row [param from] on ends, before [param limit]: [param from] when it takes none.
## [param native]: the `GSSimServerTick`. [param pairs]: each row's commands.
func reach(from: int, limit: int, tick: int, ids: Array[int], players: Dictionary, pairs: Array, settled: FcSettledPass, native: Object) -> int:
	var first := -1
	var count := 0
	for i in range(from, limit):
		var player: FcPlayerBody = players[ids[i]]
		var fire: GSWeaponCommand = pairs[i][1]
		var ask := -1
		if player._settled_tick == tick:
			ask = settled.ask_of(player, tick, fire)
		elif _quiet:
			ask = settled.quiet_ask_of(player, tick, fire)
		if ask < 0 or (count > 0 and ask != first + count):
			break
		if count == 0:
			first = ask
		count += 1
	if count == 0:
		return from
	var took: int = native.walk_turns(first, count, settled.hulls) if _quiet else native.walk_span(first, count, settled.hulls)
	taken += took
	return from + took

extends RefCounted
## The walk's question about all players in one [code]GSSimPlayerState.run_walk[/code] call over rows written on change (cvar
## docs/native-server-tick.md). It answers for the bodies; gs-sim takes the weapon turns after the loop.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const FcRosterWalk := preload("fc_roster_walk.gd")
## `GSSimPlayerState`'s level with `tell_rests` and WALK_TURNS, `GSSimServerTick`'s with `walk_rows`, gs-weapon's whose
## arsenal tells the table, and gs-player-controller's whose batch takes standing players in runs.
const STATE_API := 20
const TICK_API := 12
const GSW_LEVEL := 88
const RESTS_LEVEL := 73

## Quiet turns after another, which wrote only what changed, for the parity suite.
static var quiet_lean: int = 0
## Players taken in runs, for the parity suite.
static var taken: int = 0
## Ticks answered, for the parity suite.
static var passes: int = 0
static var _checked := false
static var _ok := false

var _roster := FcRosterWalk.new()


static func available() -> bool:
	if not _checked:
		_checked = true
		var state: int = ClassDB.class_get_integer_constant(FcPlayerRow.CLASS, &"API") if ClassDB.class_exists(FcPlayerRow.CLASS) else 0
		var tick: int = ClassDB.class_get_integer_constant(FcPlayerRow.TICK_CLASS, &"API") if ClassDB.class_exists(FcPlayerRow.TICK_CLASS) else 0
		var gsw := GSAddonApi.build_level("gs_weapon")
		var gpc := GSAddonApi.build_level("gs_player_controller")
		_ok = state >= STATE_API and tick >= TICK_API and gsw >= GSW_LEVEL and gpc >= RESTS_LEVEL
		FcPlayerRow.resident = _ok
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "the walk rows need %s API %d (have %d), %s API %d (have %d), gs_weapon level %d (have %d) and gs_player_controller level %d (have %d); every player's turn is walked whole" % [FcPlayerRow.CLASS, STATE_API, state, FcPlayerRow.TICK_CLASS, TICK_API, tick, GSW_LEVEL, gsw, RESTS_LEVEL, gpc])
	return _ok

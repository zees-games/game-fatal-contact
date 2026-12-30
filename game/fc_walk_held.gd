extends RefCounted
## The roster's passes after a player whose motor the batch leaves to script. A client's body collides
## where he saw the others, outside the hull world, so the batch cannot run past his row and the passes had no motor answer for the players
## after him: each took his turn one by one. Now they are asked once his turn is over.

const FcNativePhases := preload("fc_native_phases.gd")

## Rows left from which a second ask in one tick pays: a pass walks the whole roster.
static var least: int = 40
## gs-player-controller's level whose batch answers a row ahead of its finish ([code]answered[/code]).
const BATCH_LEVEL := 76
static var _checked := false
static var _ok := false
## Times the passes were asked after a held turn, for the parity suite.
static var asks: int = 0


static func ready() -> bool:
	if not _checked:
		_checked = true
		var level := GSAddonApi.build_level("gs_player_controller")
		_ok = level >= BATCH_LEVEL
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "the walk after a held turn needs gs_player_controller level %d (have %d); players after a client's turn are walked one by one" % [BATCH_LEVEL, level])
	return _ok

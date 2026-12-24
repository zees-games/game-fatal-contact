extends RefCounted

## The killcam's rows of every body in one gs-sim call ([code]GSSimKillcamRows[/code]), for [code]GSKillcamHost.rows_fn[/code].
## [method FcKillcamBodies.state_of] stays the specification, and records each player this leaves: a subclass of [FcPlayer],
## a body [code]present()[/code] has not placed yet, one whose marks are not made.

const KillPov := preload("fc_kill_pov.gd")
const FcPlayer := preload("fc_player.gd")
const FcPlayerState := preload("fc_player_state.gd")
const CLASS := &"GSSimKillcamRows"
## The class's layout level this file is written for.
const API := 1

## cvar [code]cl_killcam_native[/code] (default on): off, the script reads every body.
static var enabled := true

static var _checked := false
static var _rows: Object = null


## Whether this install's library records rows.
static func available() -> bool:
	if not _checked:
		_checked = true
		if ClassDB.class_exists(CLASS) and ClassDB.class_get_integer_constant(CLASS, &"API") == API \
				and GSKillViewRing.AUX == KillPov.SIZE:
			_rows = ClassDB.instantiate(CLASS)
			_rows.call(&"setup", FcPlayer, [GSFpsController, FcPlayerState.HeadlessController], GSFpsMotor, GSFpsTunables,
				GSWeaponArsenal, GSFpsState.Mode.GROUND)
	return _rows != null


## [code]GSKillcamHost.rows_fn[/code]: the places left for the script.
static func record(players: Array, ids: Array, shot: Dictionary) -> PackedInt32Array:
	if enabled and available():
		return _rows.call(&"record", players, ids, shot)
	return PackedInt32Array(range(players.size()))

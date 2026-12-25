extends RefCounted
## The roster's passes after a player whose motor the batch leaves to script (cvar sv_native_walk_held). A client's body collides
## where he saw the others, outside the hull world, so the batch cannot run past his row and the passes had no motor answer for the players
## after him: each took his turn one by one. Now they are asked once his turn is over. Checked by [code]headless_roster_turn_parity[/code].

const FcNativePhases := preload("fc_native_phases.gd")

## cvar sv_native_walk_held: 1 asks the passes after a held turn for the rest of the roster, 0 asks them once a tick, at the first turn.
static var enabled := true
## Rows left from which a second ask in one tick pays: a pass walks the whole roster.
static var least: int = 40
## gs-player-controller's level whose batch answers a row ahead of its finish ([code]answered[/code]).
const BATCH_LEVEL := 76
static var _checked := false
static var _ok := false
## Times the passes were asked after a held turn, for the parity suite.
static var asks: int = 0

## Roster rows from the first on whose turns were over when the passes ran: left out of them.
var done: int = 0
var _done_tick: int = -1
var _kept := PackedInt32Array()


static func ready() -> bool:
	if not _checked:
		_checked = true
		var level := GSAddonApi.build_level("gs_player_controller")
		_ok = level >= BATCH_LEVEL
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_walk_held needs gs_player_controller level %d (have %d); players after a client's turn are walked one by one" % [BATCH_LEVEL, level])
	return enabled and _ok


## Whether the answer of the next motor row after roster row [param i] is still to come. [param motor_rows]: each roster row's
## motor row, below zero without one.
static func waits(i: int, motor_rows: PackedInt32Array, motors: GSFpsMotorBatch) -> bool:
	var next := next_row(i, motor_rows)
	return next >= 0 and motors.ready_to(next, next + 1) == next


static func next_row(i: int, motor_rows: PackedInt32Array) -> int:
	for k in range(i + 1, motor_rows.size()):
		if motor_rows[k] >= 0:
			return motor_rows[k]
	return -1


## The turns of the first [param count] roster rows are over in tick [param tick].
func over(count: int, tick: int) -> void:
	done = count
	_done_tick = tick


## Leaves the rows that are done in tick [param tick] out of [param rows]; [method show] puts them back.
func hide(rows: PackedInt32Array, tick: int) -> PackedInt32Array:
	if _done_tick != tick:
		done = 0
	if _kept.size() < done:
		var _r := _kept.resize(rows.size())
	for k in range(done):
		_kept[k] = rows[k]
		rows[k] = -1
	return rows


func show(rows: PackedInt32Array) -> PackedInt32Array:
	for k in range(done):
		rows[k] = _kept[k]
	return rows

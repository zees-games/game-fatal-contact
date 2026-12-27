extends RefCounted
## The players' pre-motor pass in one gs-sim call (docs/native-server-tick.md): [code]GSSimServerTick.pre_states[/code] answers
## every gathered player's body gate and ladder wish from its controller's state columns and [method FcPlayerBody.pre_head]'s
## floats, and [method FcPlayerBody.pre_apply] writes them back.

const FcPlayerBody := preload("fc_player_sim.gd")

## Players calls since start whose rows were filled before the controller batch.
static var fill_calls := 0
## Of those, the ones answered from state columns.
static var states_calls := 0
## Floats per row in and out of pre_states (gs_sim_players::pre HEAD, and OUT with the clear mark last).
const HEAD := 6
const STATES_OUT := 5

var _native: Object = null
## Rows the roster fill answered (sv_native_fill), and those that sat the tick out.
var _filled := Vector2i.ZERO
## This tick's rows and the answer.
var rows := PackedFloat64Array()
var out := PackedFloat64Array()
## This tick's controllers' state columns by row, shared with the states.
var states: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain Array; only references are stored


## Made once with the game's scripts; without the library there is no kernel and no players' pass.
func _init() -> void:
	if GSSim.has(&"players"):
		_native = ClassDB.instantiate(&"GSSimServerTick")
		_native.configure(GSFpsState.Mode.GROUND, GSWeaponAccuracyClass.FLINCH_SEC)


## Makes room for [param n] players' rows.
func begin(n: int) -> void:
	rows.resize(maxi(rows.size(), n * HEAD))
	states.resize(maxi(states.size(), n))


## Answers the first [param count] rows of [member states] and their heads in [member rows]: [constant STATES_OUT] floats
## per row in [member out], the last 1 where the player is clear of [param volumes] (null: always 0).
func run_states(count: int, tick: int, delta: float, volumes: Object, below: Vector3, above: Vector3) -> void:
	out = _native.pre_states(states, rows, count, tick, delta, FcPlayerBody.BODY_MAX_GAP, volumes, below, above)
	states_calls += 1


## Counts one call whose [param count] rows gs-sim filled and answered itself, [param sat] of them sitting the tick out.
func tally_native(count: int, sat: int) -> void:
	states_calls += int(count > 0)
	_filled += Vector2i(count, sat)


## Rows answered by gs-sim since the library was loaded, and of those the rows that sat the tick out.
func counters() -> Vector2i:
	if _native == null:
		return _filled
	var c: PackedInt64Array = _native.counters()
	return _filled + (Vector2i(c[9], c[10]) if c.size() > 10 else Vector2i.ZERO)

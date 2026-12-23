extends RefCounted
## The players' pre-motor pass in one gs-sim call (cvar sv_native_player_pass, docs/native-server-tick.md): rows from
## [code]FcPlayerBody.pre_row[/code], [code]GSSimServerTick.pre[/code] (API 6) answers gate and wish for the roster, and
## [code]FcPlayerBody.pre_apply[/code] writes them back, bit for bit tick_pre + body_delta (headless_player_pass_parity).

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")

## cvar sv_native_player_pass: 1 runs the pass through gs-sim, 0 per player in script (the fallback).
static var enabled := true
## cvar sv_native_players_rows: 1 fills the players call's rows (sv_native_players) through this pass before
## gs-player-controller's [code]tick_filled[/code], with no script hook per row before the controller; 0 keeps the
## per-row pre hook (the fallback).
static var rows_fill := true
## cvar sv_native_pre_states: 1 hands that pass each controller's own state columns and takes the map volume marks from
## the same answer ([code]GSSimServerTick.pre_states[/code], API 9); 0 writes the rows and asks the marks apart (the fallback).
static var states_fill := true
## Players calls since start whose rows were filled here, and those that ran the per-row pre hook.
static var fill_calls := 0
static var hook_calls := 0
## Of the filled calls, those answered from state columns.
static var states_calls := 0
## Floats per row in and out (gs_sim_players::pre IN and OUT).
const IN := 13
const OUT := 4
## Floats per row in and out of pre_states (gs_sim_players::pre HEAD, and OUT with the clear mark last).
const HEAD := 6
const STATES_OUT := 5

var _native: Object = null
var _missing := false
## Rows the roster fill answered (sv_native_fill), and those that sat the tick out.
var _filled := Vector2i.ZERO
var _states_known := false
var _states_there := false
## This tick's rows and the answer.
var rows := PackedFloat64Array()
var out := PackedFloat64Array()
## Whether this tick's batched loop gathers rows ([method begin]).
var active := false
## This tick's controllers' state columns by row, shared with the states (pre_states).
var states: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain Array; only references are stored


## Decides this tick's path and sizes the rows for [param n] players.
func begin(n: int) -> void:
	active = enabled and FcPlayerBody.body_cols and _lane_ready()
	if active and rows.size() < n * IN:
		rows.resize(n * IN)


## Whether the players call can fill its rows through this pass this tick (the cvar on and the gs-sim lane there).
func fill_ready() -> bool:
	return enabled and FcPlayerBody.body_cols and _lane_ready()


## Whether this tick's rows go as state columns and [constant HEAD] floats; makes room for [param n]. After [method begin].
func states_ready(n: int) -> bool:
	if not (states_fill and active):
		return false
	if not _states_known:
		_states_known = true
		_states_there = ClassDB.class_has_method(&"GSSimServerTick", &"pre_states")
		if not _states_there:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_pre_states: gs-sim lacks GSSimServerTick.pre_states (API 9); script writes the players' rows")
	if _states_there and states.size() < n:
		states.resize(n)
	return _states_there


## Answers the first [param count] rows of [member states] and their heads in [member rows]: [constant STATES_OUT] floats
## per row in [member out], the last 1 where the player is clear of [param volumes] (null: always 0). False: no answer.
func run_states(count: int, tick: int, delta: float, volumes: Object, below: Vector3, above: Vector3) -> bool:
	out = _native.pre_states(states, rows, count, tick, delta, FcPlayerBody.BODY_MAX_GAP, volumes, below, above)
	var answered := out.size() >= count * STATES_OUT
	states_calls += int(answered)
	return answered


## [method run] for rows gathered for [method run_states], which gave no answer: writes [method FcPlayerBody.pre_row]'s rows.
func run_widened(count: int, tick: int, delta: float) -> void:
	var wide := PackedFloat64Array()
	wide.resize(count * IN)
	for k in range(count):
		var h := k * HEAD
		var at := k * IN
		var f: PackedFloat64Array = states[k]
		wide[at] = tick
		wide[at + 1] = rows[h]
		wide[at + 2] = rows[h + 1]
		wide[at + 3] = delta
		wide[at + 4] = rows[h + 2]
		wide[at + 5] = f[13]
		wide[at + 6] = rows[h + 3]
		wide[at + 7] = f[9]
		wide[at + 8] = f[17]
		wide[at + 9] = f[22]
		wide[at + 10] = f[12]
		wide[at + 11] = rows[h + 4]
		wide[at + 12] = rows[h + 5]
	out = _native.pre(wide, count, FcPlayerBody.BODY_MAX_GAP)


## Counts one players call: the per-row hook is a script call under the players phase (headless_native_tick_coverage
## finds it); a filled call adds no native tally there, which the activity lane's own notes keep (headless_motor_batch).
static func tally_fill(filled: bool) -> void:
	if filled:
		fill_calls += 1
	else:
		hook_calls += 1
		FcNativePhases.tally(FcNativePhases.PLAYERS, false)


## Answers the first [param count] rows; [member out] holds [constant OUT] floats per row.
func run(count: int) -> void:
	out = _native.pre(rows, count, FcPlayerBody.BODY_MAX_GAP)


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


func _lane_ready() -> bool:
	if _native != null:
		return true
	if _missing:
		return false
	if not (ClassDB.class_exists(&"GSSimServerTick") and ClassDB.class_has_method(&"GSSimServerTick", &"pre")):
		_missing = true
		GSLog.warn(FcNativePhases.CHANNEL, "sv_native_player_pass: gs-sim lacks GSSimServerTick.pre (API 6); the players' pass stays in script")
		return false
	_native = ClassDB.instantiate(&"GSSimServerTick")
	_native.configure(GSFpsState.Mode.GROUND, GSWeaponAccuracyClass.FLINCH_SEC)
	return true

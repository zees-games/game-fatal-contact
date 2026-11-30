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
## Players calls since start whose rows were filled here, and those that ran the per-row pre hook.
static var fill_calls := 0
static var hook_calls := 0
## Floats per row in and out (gs_sim_players::pre IN and OUT).
const IN := 13
const OUT := 4

var _native: Object = null
var _missing := false
## This tick's rows and the answer.
var rows := PackedFloat64Array()
var out := PackedFloat64Array()
## Whether this tick's batched loop gathers rows ([method begin]).
var active := false


## Decides this tick's path and sizes the rows for [param n] players.
func begin(n: int) -> void:
	active = enabled and FcPlayerBody.body_cols and _lane_ready()
	if active and rows.size() < n * IN:
		rows.resize(n * IN)


## Whether the players call can fill its rows through this pass this tick (the cvar on and the gs-sim lane there).
func fill_ready() -> bool:
	return enabled and FcPlayerBody.body_cols and _lane_ready()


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


## Rows answered by gs-sim since the library was loaded, and of those the rows that sat the tick out.
func counters() -> Vector2i:
	if _native == null:
		return Vector2i.ZERO
	var c: PackedInt64Array = _native.counters()
	return Vector2i(c[9], c[10]) if c.size() > 10 else Vector2i.ZERO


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

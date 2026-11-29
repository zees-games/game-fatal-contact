extends RefCounted
## The players' pre-motor pass in one gs-sim call (cvar sv_native_player_pass, docs/native-server-tick.md): the
## batched players' loop gathers every ticking player's body gate inputs and ladder move into packed rows
## ([code]FcPlayerBody.pre_row[/code]), gs-sim's [code]GSSimServerTick.pre[/code] (API 6) answers the gate and the
## wish for the whole roster, and [code]FcPlayerBody.pre_apply[/code] writes them back: the same states to the bit
## as [code]tick_pre[/code] then [code]body_delta[/code] per player (headless_player_pass_parity).

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_body.gd")

## cvar sv_native_player_pass: 1 runs the pass through gs-sim, 0 per player in script (the fallback).
static var enabled := true
## Ticks whose `sv_native_players` call took its rows from this pass (gs-player-controller 60's tick_filled).
static var filled_calls: int = 0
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

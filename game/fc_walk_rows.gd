extends RefCounted
## The walk's question about all players in one [code]GSSimPlayerState.run_walk[/code] call over rows written on change (cvar
## sv_native_walk_rows, docs/native-server-tick.md). It answers for the bodies; gs-sim takes the weapon turns after the loop.

const FcFlashlight := preload("fc_flashlight.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcNativeVitals := preload("fc_native_vitals.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const FcRosterWalk := preload("fc_roster_walk.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")
const FcWalkTold := preload("fc_walk_told.gd")
## `GSSimPlayerState`'s level with `tell_rests` and WALK_TURNS, `GSSimServerTick`'s with `walk_rows`, gs-weapon's whose
## arsenal tells the table, and gs-player-controller's whose batch takes standing players in runs.
const STATE_API := 20
const TICK_API := 12
const GSW_LEVEL := 88
const RESTS_LEVEL := 73
## Floats per row of [member out]: 0.0 for a turn to walk whole, else a quiet one, then what the turn needs.
const OUT := 5
## Metres above the fall-out height a quiet player's feet stay: at the edge itself the script's own test decides.
const FLOOR_MARGIN := 0.01
## The controller batch's row of a player without a motor tick.
const NO_MOTOR := -2
## What `run_walk` is asked for: quiet turns, and the weapon turns left out ([code]WALK_TURNS[/code]).
const WALK_HOW := 2 | 16

## cvar sv_native_walk_rows: 1 asks gs-sim about every player's turn from its own rows, 0 walks every turn whole.
static var enabled := true
## Quiet turns after another, which wrote only what changed, for the parity suite.
static var quiet_lean: int = 0
## Players taken in runs, for the parity suite.
static var taken: int = 0
## Ticks answered, for the parity suite.
static var passes: int = 0
static var _checked := false
static var _ok := false

## The tick [method run] last answered.
var answered: int = -1
## That tick's answers, [constant OUT] floats a roster row.
var out := PackedFloat64Array()
var _roster := FcRosterWalk.new()
var _ruled: Object = null
## The native reads of this tick ([code]GSSimRosterWalk[/code]), null in a tick it refused.
var _loops: Object = null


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
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_walk_rows needs %s API %d (have %d), %s API %d (have %d), gs_weapon level %d (have %d) and gs_player_controller level %d (have %d); every player's turn is walked whole" % [FcPlayerRow.CLASS, STATE_API, state, FcPlayerRow.TICK_CLASS, TICK_API, tick, GSW_LEVEL, gsw, RESTS_LEVEL, gpc])
	return _ok


## Whether the walk may run while gs-sim takes the weapon turns after it.
static func ready() -> bool:
	return enabled and available() and FcNativeVitals.enabled and FcPlayerBody.idle_row_lane and not FcPlayerBody.head_verify


## Answers the roster [param ids] at [param tick] and stamps each player's lane and turn; false leaves every turn to be walked
## whole. [param rows]: 0 or more for a player to ask about, [param pairs]: the commands, both by roster index.
## [param motor_rows]: the controller batch's rows.
# native-twin: GSSimPlayerState.run_walk
func run(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object,
		prefilter: FcVolumePrefilter, motor_rows: PackedInt32Array) -> bool:
	if ids.is_empty() or not ready():
		return false
	var map: FcMap = (players[ids[0]] as FcPlayerBody)._map
	if map == null or not prefilter.can_mark(map) or (map.mechanics != null and map.mechanics.acts()):
		return false
	if state != _ruled:
		_ruled = state
		state.set_walk_rules(FcVolumePrefilter.SLACK, FLOOR_MARGIN, FcFlashlight.BUTTON, FcVolumePrefilter.BELOW, FcVolumePrefilter.ABOVE)
	if not _tell(tick, ids, players, rows, pairs, state):
		return false
	var _rests: bool = state.tell_rests(tick, _loops.rests(motor_rows, NO_MOTOR))
	var bottom := map.bounds.position.y if map.is_imported() and not map.spawns.is_empty() else -INF
	var answer: Variant = state.run_walk(tick, WALK_HOW, map.get_instance_id(), bottom, prefilter.volumes())
	# A panic in the native call answers null: a release build would read it through a typed local and die without a word.
	out = answer if answer is PackedFloat64Array else PackedFloat64Array()
	if out.size() != ids.size() * OUT:
		return false
	var told: PackedInt32Array = state.walk_lanes()
	if told.size() != ids.size():
		return false
	var _overruled: bool = _loops.stamp(tick, out, OUT, told, false, 0)
	answered = tick
	passes += 1
	return true


## Has gs-sim read the players and tell the table what changed since the last tick (weapons, commands, gates). False when it
## does not answer: nobody to ask, commands not told in one call, guards compared, a player of its own kind.
# native-twin: GSSimRosterWalk.tell
func _tell(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object) -> bool:
	_loops = null
	if FcWalkTold.live == null or FcWalkTold.live != state or not FcPlayerRow.guard_on_write:
		return false
	var native := _roster.ready()
	if native == null:
		return false
	var how := int(FcPlayerBody.weapon_cooling_row and FcPlayerBody.cooling_lane) | int(FcPlayerBody.wide_lanes) << 1
	var told: int = native.tell(state, players, ids, rows, pairs, tick, how, AwWeaponIds.thrown_slot())
	if told < 0:
		FcRosterWalk.refused += 1
		return false
	_loops = native
	FcRosterWalk.passes += 1
	if told == 0:
		return false
	FcWalkTold.passes += 1
	return true


## One byte per roster row, 1 where [method run]'s answer lets a turn be taken in a run; empty when nobody's may.
# native-twin: GSSimRosterWalk.spans
func spans(tick: int) -> PackedByteArray:
	return _loops.spans(tick)


## Where the run of quiet turns from row [param from] on ends, before [param limit]: gs-sim asks each row again as it stands and
## files the hulls.
# native-twin: GSSimServerTick.walk_rows
func reach(from: int, limit: int, native: Object) -> int:
	var end: int = native.walk_rows(from, limit)
	taken += end - from
	return end


## One word per row of the run [method reach] just took: [FcPlayerBody]'s LEFT flags, or -1 for a turn to walk whole.
# native-twin: GSSimPlayerState.leave_turns
func left(from: int, to: int) -> PackedInt32Array:
	return _ruled.leave_turns(from, to)


## [param player]'s quiet turn was walked whole after all, so his next is written whole.
# native-twin: GSSimPlayerState.forget_leave
func unleft(player: FcPlayerBody) -> void:
	_ruled.forget_leave(player.state_row.slot)

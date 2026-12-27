extends RefCounted
## The walk's question about all players in one [code]GSSimPlayerState.run_walk[/code] call over rows written on change (cvar
## sv_native_walk_rows, docs/native-server-tick.md). Stands in for [FcLanePass], [FcSettledPass]'s ask and [FcWalkSpans]'
## reach; turns still leave through [method FcSettledPass.leave] and [method FcSettledPass.quiet].

const FcFlashlight := preload("fc_flashlight.gd")
const FcLanePass := preload("fc_lane_pass.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const FcRosterWalk := preload("fc_roster_walk.gd")
const FcSettledPass := preload("fc_settled_pass.gd")
const FcSpreadPass := preload("fc_spread_pass.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")
const FcWalkAims := preload("fc_walk_aims.gd")
const FcWalkTold := preload("fc_walk_told.gd")
const FcWalkViews := preload("fc_walk_views.gd")
const FcWalkSpans := preload("fc_walk_spans.gd")
## `GSSimPlayerState`'s level with `run_walk`, `GSSimServerTick`'s with `walk_rows` and gs-weapon's whose arsenal tells the table.
const STATE_API := 9
const TICK_API := 12
const GSW_LEVEL := 88
## `GSSimPlayerState`'s level with `moved_commands`.
const COMMANDS_API := 12
## `GSSimPlayerState`'s level with `leave_walk`.
const LEAVE_API := 14
const QUIET_LEAVE_API := 15
## `GSSimPlayerState`'s level with `tell_rests` and WALK_TURNS, and gs-player-controller's whose batch takes standing players in runs.
const TURNS_API := 20
const RESTS_LEVEL := 73
## The controller batch's row of a player without a motor tick.
const NO_MOTOR := -2
## `GSSimPlayerState`'s WALK flags.
const WALK_COOLING := 4
const WALK_SPREADS := 8
const WALK_TURNS := 16

## cvar sv_native_walk_rows: 1 asks gs-sim about every player's turn from its own rows, 0 asks each player in script.
static var enabled := true
## cvar sv_native_walk_commands: 1 has gs-sim say whose command moved, 0 leaves the lanes and turns to the script's passes.
static var commands := true
## cvar sv_native_walk_leave: 1 has gs-sim say what each settled turn it took still changes on the player, 0 writes it all.
static var leaves := true
## cvar sv_native_walk_quiet_leave: 1 has it say the same of the quiet turns, 0 writes the body's half of those whole.
static var quiet_leaves := true
## cvar sv_native_walk_turns: 1 walks the bodies in runs while gs-sim takes the weapon turns after the loop, 0 one by one.
static var turns := true
## Settled turns that wrote only that, for the parity suite.
static var left_lean: int = 0
## Quiet turns that did.
static var quiet_lean: int = 0
static var _leaves_ok := false
static var _quiet_leaves_ok := false
static var _commands_ok := false
static var _turns_ok := false
## Whether gs-player-controller's motor batch can run before its first row's finish; set once by [method available].
static var rests_ok := false
static var _aims_ok := false
static var _checked := false
static var _ok := false
## Ticks answered, for the parity suite.
static var passes: int = 0

## The tick [method run] last answered.
var answered: int = -1
## Whether gs-sim's walk queues the spreads of the settled turns it takes in that tick.
var queues := false
## Whether gs-sim called a turn settled that the stamp did not: its queued spread must be withdrawn.
var overruled := false
## Whether that tick's weapon turns come after the walk, so its answers are about the bodies alone.
var bodies := false
var _ruled: Object = null
## Each roster player's view pitch, NaN for one not asked about; empty where script keeps the views.
var _pitches := PackedFloat64Array()
## The native reads of this tick ([code]GSSimRosterWalk[/code]), null in a tick it refused.
var _loops: Object = null


static func available() -> bool:
	if not _checked:
		_checked = true
		var state: int = ClassDB.class_get_integer_constant(FcPlayerRow.CLASS, &"API") if ClassDB.class_exists(FcPlayerRow.CLASS) else 0
		var tick: int = ClassDB.class_get_integer_constant(FcPlayerRow.TICK_CLASS, &"API") if ClassDB.class_exists(FcPlayerRow.TICK_CLASS) else 0
		var gsw := GSAddonApi.build_level("gs_weapon")
		_ok = state >= STATE_API and tick >= TICK_API and gsw >= GSW_LEVEL
		FcPlayerRow.resident = _ok
		_commands_ok = _ok and state >= COMMANDS_API
		_aims_ok = _ok and state >= FcWalkAims.STATE_API
		_leaves_ok = _ok and state >= LEAVE_API
		_quiet_leaves_ok = _ok and state >= QUIET_LEAVE_API
		rests_ok = GSAddonApi.build_level("gs_player_controller") >= RESTS_LEVEL
		_turns_ok = _ok and state >= TURNS_API and rests_ok
		if _ok and not _turns_ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_walk_turns needs %s API %d (have %d) and gs_player_controller level %d; bodies are walked one by one" % [FcPlayerRow.CLASS, TURNS_API, state, RESTS_LEVEL])
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_walk_rows needs %s API %d (have %d), %s API %d (have %d) and gs_weapon level %d (have %d); each player is asked in script" % [FcPlayerRow.CLASS, STATE_API, state, FcPlayerRow.TICK_CLASS, TICK_API, tick, GSW_LEVEL, gsw])
	return _ok


## Whether the walk may run while gs-sim takes the weapon turns after it.
static func turns_ready() -> bool:
	return enabled and turns and available() and _turns_ok


## Answers the roster [param ids] at [param tick] ([param rows] and [param pairs] by roster index, as [method FcLanePass.run]
## takes them) and stamps each player's lane and turn; false when the script's passes must. [param settled] gets the answers,
## [param lending] as [method FcSettledPass.run] has it. [param motor_rows]: the controller batch's rows when the weapon turns come after the walk.
func run(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object,
		lanes: FcLanePass, settled: FcSettledPass, prefilter: FcVolumePrefilter, lending: bool, motors: GSFpsMotorBatch,
		motor_rows := PackedInt32Array()) -> bool:
	if not enabled or ids.is_empty() or not available():
		return false
	var how := FcSettledPass.wants(lending)
	var map: FcMap = (players[ids[0]] as FcPlayerBody)._map
	if how == 0 or map == null or not prefilter.can_mark(map) or (map.mechanics != null and map.mechanics.acts()):
		return false
	if state != _ruled:
		_ruled = state
		state.set_walk_rules(FcVolumePrefilter.SLACK, FcSettledPass.FLOOR_MARGIN, FcFlashlight.BUTTON, FcVolumePrefilter.BELOW, FcVolumePrefilter.ABOVE)
	bodies = not motor_rows.is_empty()
	if bodies and (how & 2) == 0:
		return false
	var views := not bodies and FcWalkViews.enabled and FcWalkViews.available()
	_pitches.clear()
	if views:
		var _r := _pitches.resize(ids.size())
		_pitches.fill(NAN)
	if not _tell(tick, ids, players, rows, pairs, state, lanes):
		return false
	if FcSpreadPass._cooling:
		how |= WALK_COOLING
	queues = not bodies and FcSpreadPass.due_enabled and FcSpreadPass._due_ok
	if queues:
		how |= WALK_SPREADS
	if bodies:
		how = 2 | WALK_TURNS
		var _rests: bool = state.tell_rests(tick, _loops.rests(motor_rows, NO_MOTOR))
	var bottom := map.bounds.position.y if map.is_imported() and not map.spawns.is_empty() else -INF
	var told_views := views and FcWalkViews.tell(state, tick, _pitches)
	var out := FcSettledPass.rows_of(state.run_walk(tick, how, map.get_instance_id(), bottom, prefilter.volumes()))
	if out.size() != ids.size() * FcSettledPass.OUT:
		return false
	var told: PackedInt32Array = state.walk_lanes()
	if told.size() != ids.size():
		return false
	settled.adopt(out)
	var aims := not bodies and _aims_ok and FcWalkAims.enabled
	if aims:
		FcWalkAims.begin(motors)
	overruled = _loops.stamp(tick, out, FcSettledPass.OUT, told, aims, FcWalkAims.WIDTH)
	if aims:
		FcWalkAims.ask_all(_loops.aim_rows(), _loops.aim_pitches())
		FcWalkAims.run(state, FcPlayerBody.eye_height(), tick if told_views else -1)
	answered = tick
	passes += 1
	FcLanePass.passes += 1
	return true


## Has gs-sim read the players and tell the table what changed since the last tick (weapons, commands, gates). False when it
## does not answer: nobody to ask, commands not told in one call, guards compared, a player of its own kind.
func _tell(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object, lanes: FcLanePass) -> bool:
	_loops = null
	if not commands or not _commands_ok or FcWalkTold.live == null or FcWalkTold.live != state or not FcPlayerRow.guard_on_write:
		return false
	var native := lanes.roster.ready()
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
	if not _pitches.is_empty():
		_pitches = native.pitches()
	FcWalkTold.passes += 1
	return true


## Where the run of settled and quiet turns from row [param from] on ends, before [param limit], as
## [method FcWalkSpans.reach]: gs-sim asks each row again as it stands and files the hulls.
func reach(from: int, limit: int, native: Object) -> int:
	var end: int = native.walk_rows(from, limit)
	FcWalkSpans.taken += end - from
	return end


## One word per row of the run [method reach] just took: [FcPlayerBody]'s LEFT flags, or -1 for a quiet turn script writes whole. Empty when
## script writes every turn whole.
func left(from: int, to: int) -> PackedInt32Array:
	if bodies:
		if not (leaves and _leaves_ok and quiet_leaves and _quiet_leaves_ok and FcPlayerBody.lean_tick):
			return PackedInt32Array()
		return _ruled.leave_turns(from, to)
	if not (leaves and _leaves_ok and queues) or overruled or not FcPlayerBody.eyes_on_shot or not FcPlayerBody.lean_tick:
		return PackedInt32Array()
	if quiet_leaves and _quiet_leaves_ok and not FcPlayerBody.lane_verify:
		return _ruled.leave_turns(from, to)
	return _ruled.leave_walk(from, to)


## [param player]'s quiet turn was walked whole after all, so his next is written whole.
func unleft(player: FcPlayerBody) -> void:
	if quiet_leaves and _quiet_leaves_ok:
		_ruled.forget_leave(player.state_row.slot)

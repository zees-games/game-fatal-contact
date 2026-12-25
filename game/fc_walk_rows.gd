extends RefCounted
## The walk's question about all players in one [code]GSSimPlayerState.run_walk[/code] call over rows written on change (cvar
## sv_native_walk_rows, docs/native-server-tick.md). Stands in for [FcLanePass], [FcSettledPass]'s ask and [FcWalkSpans]'
## reach; turns still leave through [method FcSettledPass.leave] and [method FcSettledPass.quiet].

const FcFlashlight := preload("fc_flashlight.gd")
const FcLanePass := preload("fc_lane_pass.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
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
const FcGrenadeCook := preload("fc_grenade_cook.gd")
## `GSSimPlayerState`'s level with `run_walk`, `GSSimServerTick`'s with `walk_rows` and gs-weapon's whose arsenal tells the table.
const STATE_API := 9
const TICK_API := 12
const GSW_LEVEL := 88
## `GSSimPlayerState`'s level with `moved_commands`, and its buttons for a player not asked about.
const COMMANDS_API := 12
const COMMAND_NONE := -9223372036854775807 - 1
## `GSSimPlayerState`'s level with `leave_walk`.
const LEAVE_API := 14
const QUIET_LEAVE_API := 15
## `GSSimPlayerState`'s level with `tell_rests` and WALK_TURNS, and gs-player-controller's whose batch takes standing players in runs.
const TURNS_API := 20
const RESTS_LEVEL := 73
## The controller batch's row of a player without a motor tick.
const NO_MOTOR := -2
## `GSSimPlayerState`'s GATE and WALK flags.
const GATE_OPEN := 1
const GATE_SHOOTS_SPRINTING := 2
const GATE_LIGHT_HELD := 4
const WALK_COOLING := 4
const WALK_SPREADS := 8
const WALK_TURNS := 16

## cvar sv_native_walk_rows: 1 asks gs-sim about every player's turn from its own rows, 0 asks each player in script.
static var enabled := true
## cvar sv_native_walk_commands: 1 has gs-sim say whose command moved, 0 compares each player's in script.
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
static var _rests_ok := false
static var _aims_ok := false
static var _checked := false
static var _ok := false
## Ticks answered, for the parity suite.
static var passes: int = 0

## The tick [method run] last answered.
var answered: int = -1
## Whether gs-sim's walk queues the spreads of the settled turns it takes in that tick.
var queues := false
## Whether gs-sim called a turn settled that [method _stamp] did not: its queued spread must be withdrawn.
var overruled := false
## Whether that tick's weapon turns come after the walk, so its answers are about the bodies alone.
var bodies := false
var _ruled: Object = null
## The mechanics of the map last seen: a new object is every gate's business.
var _mechanics: FcMapMechanics = null
var _asked: Array[FcPlayerBody] = []
var _asked_at := PackedInt32Array()
## One byte per [member _asked]: marked clear of the map's volumes this tick with a body inside the prefilter's reaches.
var _clear := PackedByteArray()
## Each roster player's buttons and wanted slot, as `moved_commands` takes them.
var _commands := PackedInt64Array()
## Each roster player's view pitch, NaN for one not asked about; empty where script keeps the views.
var _pitches := PackedFloat64Array()
## Each roster player's yaw where the body rests this tick, NaN for the others.
var _yaws := PackedFloat64Array()
var _roster := FcRosterWalk.new()
## The native reads of this tick ([code]GSSimRosterWalk[/code]), null while script walks the players.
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
		_rests_ok = GSAddonApi.build_level("gs_player_controller") >= RESTS_LEVEL
		_turns_ok = _ok and state >= TURNS_API and _rests_ok
		if _ok and not _turns_ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_walk_turns needs %s API %d (have %d) and gs_player_controller level %d; bodies are walked one by one" % [FcPlayerRow.CLASS, TURNS_API, state, RESTS_LEVEL])
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_walk_rows needs %s API %d (have %d), %s API %d (have %d) and gs_weapon level %d (have %d); each player is asked in script" % [FcPlayerRow.CLASS, STATE_API, state, FcPlayerRow.TICK_CLASS, TICK_API, tick, GSW_LEVEL, gsw])
	return _ok


## Whether the walk may run while gs-sim takes the weapon turns after it.
static func turns_ready() -> bool:
	return enabled and turns and available() and _turns_ok


## Whether the motor batch can be run before its first row's finish; asked once a tick.
static func rests_ready() -> bool:
	return available() and _rests_ok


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
	_asked.clear()
	_asked_at.clear()
	_clear.clear()
	_push_stale(ids, players, rows, state)
	if not _push_native(tick, ids, players, rows, pairs, state, lanes, map):
		_push(tick, ids, players, rows, pairs, state, lanes, map)
	if _asked_at.is_empty():
		return false
	if FcSpreadPass._cooling:
		how |= WALK_COOLING
	queues = not bodies and FcSpreadPass.due_enabled and FcSpreadPass._due_ok
	if queues:
		how |= WALK_SPREADS
	if bodies:
		how = 2 | WALK_TURNS
		_tell_rests(tick, ids.size(), motor_rows, state)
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
	if _loops != null:
		overruled = _loops.stamp(tick, out, FcSettledPass.OUT, told, aims, FcWalkAims.WIDTH)
		if aims:
			FcWalkAims.ask_all(_loops.aim_rows(), _loops.aim_pitches())
	else:
		_stamp(tick, out, told, aims)
	if aims:
		FcWalkAims.run(state, FcPlayerBody.eye_height(), tick if told_views else -1)
	answered = tick
	passes += 1
	FcLanePass.passes += 1
	return true


## Weapons that told the table since the last tick.
func _push_stale(ids: Array[int], players: Dictionary, rows: PackedInt32Array, state: Object) -> void:
	var stale: PackedInt32Array = state.stale_lanes()
	for i in stale:
		var player: FcPlayerBody = players[ids[i]]
		if rows[i] >= 0 and not player.rust_turn and player.weapons.is_ready():
			player.state_row.push_stale()


## [method _push] with the players read by gs-sim: script writes only the guards and gates that changed. False, with nothing
## a second walk minds, when it must read them all: commands not told in one call, guards compared, a player of its own kind.
func _push_native(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object,
		lanes: FcLanePass, map: FcMap) -> bool:
	_loops = null
	if not commands or not _commands_ok or FcWalkTold.live == null or FcWalkTold.live != state or not FcPlayerRow.guard_on_write:
		return false
	var native := _roster.ready()
	if native == null:
		return false
	if map.mechanics != _mechanics:
		_mechanics = map.mechanics
		for id in ids:
			(players[id] as FcPlayerBody).state_row.gate_moved()
	var stale: PackedInt32Array = native.gather(players, ids, rows, tick)
	if stale.size() == 1 and stale[0] < 0:
		FcRosterWalk.refused += 1
		return false
	for i in stale:
		var player: FcPlayerBody = players[ids[i]]
		var row: FcPlayerRow = player.state_row
		if not row.guard_linked:
			row.push_guard()
		var _c := player.head_gate(tick)
		if row.gate_stale or player._head_rev != row.gate_rev:
			_push_gate(player, row)
	if not stale.is_empty():
		native.again(stale, tick)
	_loops = native
	FcRosterWalk.passes += 1
	_asked_at = native.asked()
	if _asked_at.is_empty():
		return true
	if not _pitches.is_empty():
		_pitches = native.pitches()
	lanes.rule(state, (players[ids[_asked_at[0]]] as FcPlayerBody).arsenal)
	_push_moved(state.moved_told(_asked_at, GSWeaponCommand.BUTTON_AIM, FcPlayerBody.weapon_cooling_row and FcPlayerBody.cooling_lane), ids, players, pairs)
	FcWalkTold.passes += 1
	return true


## Tells the table the commands that moved, of the roster rows [param moved].
func _push_moved(moved: PackedInt32Array, ids: Array[int], players: Dictionary, pairs: Array) -> void:
	var cooling := FcPlayerBody.weapon_cooling_row and FcPlayerBody.cooling_lane
	for i in moved:
		var player: FcPlayerBody = players[ids[i]]
		player.state_row.push_told(player.weapons, pairs[i][1], cooling)


## Writes what changed since the last tick: commands, protection and gates.
func _push(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object,
		lanes: FcLanePass, map: FcMap) -> void:
	var cooling := FcPlayerBody.weapon_cooling_row and FcPlayerBody.cooling_lane
	var turned: bool = map.mechanics != _mechanics
	_mechanics = map.mechanics
	var compare := not FcPlayerRow.guard_on_write
	var ask := commands and _commands_ok
	var views := not _pitches.is_empty()
	var told: bool = ask and FcWalkTold.live != null and FcWalkTold.live == state
	if ask and not told and _commands.size() != ids.size() * 2:
		var _r := _commands.resize(ids.size() * 2)
	for i in range(ids.size()):
		var player: FcPlayerBody = players[ids[i]]
		var row: FcPlayerRow = player.state_row
		if turned:
			row.gate_moved()
		if rows[i] < 0 or not player.weapons.is_ready():
			if ask and not told:
				_commands[i * 2] = COMMAND_NONE
			continue
		if views:
			_pitches[i] = player.controller.state.pitch
		lanes.rule(state, player.arsenal)
		if not told:
			var fire: GSWeaponCommand = pairs[i][1]
			if ask:
				_commands[i * 2] = fire.buttons
				_commands[i * 2 + 1] = fire.slot
			else:
				row.push_told(player.weapons, fire, cooling)
		if compare or not row.guard_linked:
			row.push_guard()
		var clear := player.head_gate(tick) == 1.0
		if row.gate_stale or player._head_rev != row.gate_rev:
			_push_gate(player, row)
		_asked.append(player)
		var _a := _asked_at.append(i)
		var _c := _clear.append(int(clear))
	if ask:
		# A knife's wind-up may have let go of the aim key since the command was told.
		var moved: PackedInt32Array = state.moved_told(_asked_at, GSWeaponCommand.BUTTON_AIM, cooling) if told \
				else state.moved_commands(_commands, cooling)
		if told:
			FcWalkTold.passes += 1
		_push_moved(moved, ids, players, pairs)


## Names the players whose body rests, unless a script changed one since gs-sim's row was written.
func _tell_rests(tick: int, n: int, motor_rows: PackedInt32Array, state: Object) -> void:
	if _loops != null:
		var _n: bool = state.tell_rests(tick, _loops.rests(motor_rows, NO_MOTOR))
		return
	if _yaws.size() != n:
		var _r := _yaws.resize(n)
	_yaws.fill(NAN)
	for k in range(_asked.size()):
		var i := _asked_at[k]
		if motor_rows[i] == NO_MOTOR:
			var body := _asked[k].controller.state
			if not body.batch_dirty:
				_yaws[i] = body.yaw
	var _t: bool = state.tell_rests(tick, _yaws)


## [method FcSettledPass._body_may] and [method FcPlayerBody.head_gate] without what the tick decides (the light button, the
## tick's marks), and nobody watching the rig.
func _push_gate(player: FcPlayerBody, row: FcPlayerRow) -> void:
	var light := player.flashlight_cfg
	var map := player._map
	var shut := not row.owns_regen or player.flag_one_hand or player.chute_worn or player.nade_latch or FcGrenadeCook.in_hand(player) or player.fire_weapon != 0 or player.late_fire_behind != 0 \
			or not is_nan(player.late_fire_aim.x) or (light != null and (not player.flashlight_ready or light.battery)) \
			or map == null or player._rig_viewed or not player._head_reach \
			or not (map.mechanics == null or (player.ladder.volumes.is_empty() and player.swim.volumes.is_empty()))
	var flags := 0 if shut else GATE_OPEN
	if player.controller.tunables != null and player.controller.tunables.sprint_can_shoot:
		flags |= GATE_SHOOTS_SPRINTING
	if player._flashlight_held:
		flags |= GATE_LIGHT_HELD
	row.push_gate(flags, player._head_ratio, player._fall_out_depth, player.hull_slot, map.get_instance_id() if map != null else 0, player._head_rev)


## Hands each asked player his lane ([param told]) and his turn ([param out]), as [method FcSettledPass.run] leaves them.
## [param aims]: ask [FcWalkAims] for the quiet ones whose weapon needs its whole tick.
func _stamp(tick: int, out: PackedFloat64Array, told: PackedInt32Array, aims: bool) -> void:
	overruled = false
	for k in range(_asked.size()):
		var i := _asked_at[k]
		var player := _asked[k]
		var row := player.state_row
		# The row of a weapon gs-sim ticks is not kept current here: a turn handed back to script asks its lane itself.
		if not player.rust_turn:
			row.lane = told[i]
			row.lane_tick = tick
		player._settled_at = i * FcSettledPass.OUT
		var answer := out[i * FcSettledPass.OUT] if _clear[k] != 0 else 0.0
		if _clear[k] == 0 and out[i * FcSettledPass.OUT] == 2.0:
			overruled = true
		player._settled_tick = tick if answer == 2.0 else -1
		player._quiet_tick = tick if answer != 0.0 else -1
		if aims and answer != 0.0 and row.lane <= 0 and player.view == null:
			player._aim_tick = tick
			player._aim_pitch = player.controller.state.pitch
			player._aim_at = FcWalkAims.ask(i, player._aim_pitch)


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

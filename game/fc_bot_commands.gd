extends RefCounted
## The bots' intents pressed into commands by one gs-sim call ([code]GSSimBotTable.act[/code]).
## The table keeps each grenade throw and [FcBots.Mind] holds a copy, so script can carry on at any tick.
## [FcRosterBots] reads the rows, in gs-sim.

const FcBots := preload("fc_bots.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayer := preload("fc_player.gd")
const FcRosterBots := preload("fc_roster_bots.gd")

## Bot thinks closed here since start (the suites read it to know the native path ran).
static var native_thinks := 0
## Thinks the table declined, whose bots press nothing that tick.
static var script_thinks := 0

## Whether the table's throws are the minds'; false hands them over before the next call.
var synced := false
## The loops over the bots in gs-sim.
var roster := FcRosterBots.new()
var _ints := PackedInt64Array()
var _floats := PackedFloat64Array()
var _at := PackedVector3Array()
var _recoil := PackedFloat64Array()
var _shared := PackedInt64Array([1, 1, 0])
# The command buttons of each intent bit (fire, crouch, jump, walk, air jump, throw, use, stranded), the attack button and the
# buttons a coast holds.
var _rules := PackedInt64Array([
	0, GSFpsCommand.BUTTON_CROUCH, GSFpsCommand.BUTTON_JUMP, GSFpsCommand.BUTTON_WALK, GSFpsCommand.BUTTON_USER_0, 0, 0, 0,
	GSWeaponCommand.BUTTON_ATTACK, 0, 0, 0, 0, 0, GSWeaponCommand.BUTTON_USE, 0,
	GSWeaponCommand.BUTTON_ATTACK, 0, 0])


## Closes the thinks of the [param pending] bots into [param out], on [param tier]'s beats or, when it is null, on
## [member FcBots.think_every]; false, with nothing taken, when gs-sim declines.
func act(table: Object, tier: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind], pending: Array[int],
		tick: int, tick_rate: float, out: Array[Array]) -> bool:
	if not synced:
		_sync(table, players, minds)
	var n := pending.size()
	_shared[0] = FcBots.think_floor
	_shared[1] = FcBots.think_floor_engaged
	_shared[2] = AwWeaponIds.thrown_slot()
	var t_after := Time.get_ticks_usec()
	if not roster.push(players, minds, pending, tick, tick_rate):
		script_thinks += n
		return false
	FcFrameProbe.add(&"bot_after", t_after)
	var t_tail := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var t_act := Time.get_ticks_usec() if FcNativePhases.timing else 0
	var native := roster.ready()
	_ints = native.press(native.ints(), minds, players, pending)
	_floats = native.floats()
	_at = native.ats()
	_recoil = native.recoil()
	var got: PackedFloat64Array
	if tier == null:
		got = _flat(table, minds[pending[0]].t_world if n > 0 else null, tick, tick_rate)
	else:
		got = table.act(tick, tick_rate, _ints, _floats, _at, _recoil, tier, _shared)
	if t_act != 0:
		FcNativePhases.native_us[FcNativePhases.US_THINK] += Time.get_ticks_usec() - t_act
	if not native.take(got, minds, players, pending, out):
		script_thinks += n
		return false
	native_thinks += n
	if t_tail != 0: FcFrameProbe.lap(&"ba_tail", t_tail)
	return true


## The presses with the tiers off: who is near comes from [param world]'s contact columns (none: every bot thinks every tick).
func _flat(table: Object, world: FcBots.World, tick: int, tick_rate: float) -> PackedFloat64Array:
	var near: GSBotContactTable = world.table() if world != null else null
	if near == null:
		near = GSBotContactTable.new()
	var every := FcBots._every if not near.ids.is_empty() else 1
	return table.act_flat(tick, tick_rate, _ints, _floats, _at, _recoil, every, FcBots.think_near, _shared,
			near.ids, near.positions, near.flags, near.teams)


## The rules of a command and every throw under way, from script into [param table].
func _sync(table: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> void:
	_rules[17] = FcBots.held_moves()
	_rules[18] = FcBots.held_fires()
	table.call(&"set_sprint", GSFpsCommand.BUTTON_SPRINT)  # perf-lint: allow dynamic_call when the bots are handed over
	synced = bool(table.call(&"set_rules", _rules, FcBots.COOK_SEC, FcBots.THROW_GIVE_UP_SEC))  # perf-lint: allow dynamic_call when the bots are handed over
	for i in minds.size():
		if players[i] != null:
			var _known: bool = table.call(&"import_throw", i, minds[i].throw_stage, minds[i].throw_view, minds[i].throw_back, minds[i].throw_at, minds[i].throw_cook_from)  # perf-lint: allow dynamic_call when the bots are handed over

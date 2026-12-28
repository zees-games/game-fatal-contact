extends RefCounted
## The bots' begin pass: gs-sim's bot table ([FcBotState]) says who thinks and works the coasting bots' views, commands and recoil
## turns, and gs-sim's roster sets the thinking bots up. Script makes brains and runs the steps the plan names.

const FcBots := preload("fc_bots.gd")
const FcBotContacts := preload("fc_bot_contacts.gd")
const FcBotState := preload("fc_bot_state.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayer := preload("fc_player.gd")
const FcRosterSetup := preload("fc_roster_setup.gd")
const CHANNEL := "fc.bots"

## Thinking bots whose brain steps gs-sim's plan named since start (the suites read it to know the plan ran).
static var planned := 0
static var _no_rows := PackedInt32Array()


## The start of a tick's thinks for [param players]: commands into [param out] for the bots that coast (or
## stand: no body, no brain slot free, no contact row), the index into [param pending] for the ones whose brain runs.
static func begin_all(game: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind], tick: int,
		tick_rate: float, out: Array[Array], pending: Array[int]) -> void:
	var t_gate := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var world := FcBots.world_this_tick(game, tick)
	if world.bot_state == null:
		world.bot_state = FcBotState.new()
	var state: FcBotState = world.bot_state
	var got := state.begin(world, players, minds, tick)
	var native: Object = FcRosterSetup.begin(got, game, world, players, minds, tick, tick_rate) if not got.is_empty() else null
	if native == null:
		for i in players.size():
			out[i] = FcBots.stand(minds[i])
		return
	var coasting: PackedInt32Array = native.coasting()
	var firing: PackedInt32Array = native.firing() if FcBots.recoil_compensation else _no_rows
	var recoil := PackedFloat64Array()
	if not firing.is_empty():
		recoil = FcRosterSetup.recoil(native, players, minds, firing)
		firing = native.firing()
	if t_gate != 0: FcFrameProbe.lap(&"bt_gate", t_gate)
	if not native.thinking().is_empty():
		var t_setup := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		if _set_up(native, game, world, players, minds):
			pending.append_array(native.thinking())
		else:
			_stand(native.thinking(), minds, state, out)
		if t_setup != 0: FcFrameProbe.lap(&"bt_setup", t_setup)
	_stand(native.standing(), minds, state, out)
	if coasting.is_empty():
		return
	var t_coast := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	if not state.coast(coasting, firing, recoil, tick, tick_rate, out):
		for i in coasting:
			out[i] = FcBots.stand(minds[i])
	if t_coast != 0: FcFrameProbe.lap(&"bt_coast", t_coast)


## Still commands for the bots at [param rows]: rare, a join tick's brains past [member FcBots.brains_per_tick].
static func _stand(rows: Variant, minds: Array[FcBots.Mind], state: FcBotState, out: Array[Array]) -> void:
	for i: int in rows:
		out[i] = FcBots.stand(minds[i])
		state.stop(i)


## The [FcBotState] [method begin_all] worked [param tick] through, which finishes it too; null when it held no row for these bots.
static func state_at(game: Object, tick: int) -> FcBotState:
	var state: FcBotState = FcBots.world_this_tick(game, tick).bot_state
	return state if state != null and state.holds(tick) else null


## Sets up the thinking bots [param native] holds, in gs-sim: their brains' plan, their views, the teleport test. False when
## there is no contact table to do it from: then nobody thinks this tick.
static func _set_up(native: Object, game: Object, world: FcBots.World, players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> bool:
	var contacts: FcBotContacts = world._native_contacts
	if not contacts.setup_ready(world):
		return false
	var t: GSBotContactTable = world.table()
	var base := FcBots.settings_base(world, game)
	native.gather(minds, players, t._index, world.plan_gen)
	var rows: PackedInt32Array = native.rows()
	if rows.is_empty():
		return true
	var objective: GSBotObjective = world.objective if world.objective != null and world.objective.active else null
	var acts := contacts.setup_plan(native.ids(), rows, native.flags(), world.plan_epoch, base.revision, objective != null)
	if acts.size() == rows.size():
		planned += rows.size()
	else:
		# No plan: every step is taken, and the next plan starts over.
		world.plan_epoch += 1
	if acts.size() != rows.size() or acts.count(0) != acts.size():
		native.run_plan(acts, minds, world.brains, objective, t.teams)
	var hops := contacts.setup_views(rows, native.turns(), native.last(), FcBots.TELEPORT_JUMP)
	if hops.size() != rows.size():
		GSLog.error(CHANNEL, "FcBotCoast: GSSimBotContacts.setup_views declined these bots; they stand this tick")
		return false
	native.done(minds, hops, t.views, world)
	return true

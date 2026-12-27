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
## The coasting and the firing rows for [method _begin_resident]'s call.
static var _table_coasting := PackedInt32Array()
static var _table_firing := PackedInt32Array()
## [method begin_all]'s recoil rows for gs-sim, reused call to call (main thread).
static var _recoil := PackedFloat64Array()
## The thinking bots whose views gs-sim sets up: index and table row.
static var _setting: Array[int] = []
static var _setup_rows := PackedInt32Array()
## The setting bots' player ids and plan input bits (see [method FcBotContacts.setup_plan]).
static var _setup_ids := PackedInt32Array()
static var _setup_flags := PackedByteArray()
static var _no_rows := PackedInt32Array()


## [method FcBots.think_begin] for each of [param players]: commands into [param out] for the bots that coast (or
## have no body), the index into [param pending] for the ones whose brain runs.
static func begin_all(game: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind], tick: int,
		tick_rate: float, out: Array[Array], pending: Array[int]) -> void:
	var t_gate := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var world := FcBots.world_this_tick(game, tick)
	_recoil.clear()
	_setting.clear()
	_begin_resident(game, world, world._native_contacts.sim() != null, players, minds, tick, tick_rate, out, pending, t_gate)


## [method begin_all] with the bots' beat state in gs-sim ([FcBotState]): the table says who thinks and works the coasting bots'
## commands; script only sets the thinking bots up, in the row order of the script walk (brain slots are dealt in it).
static func _begin_resident(game: Object, world: FcBots.World, batch_setup: bool, players: Array[FcPlayer], minds: Array[FcBots.Mind],
		tick: int, tick_rate: float, out: Array[Array], pending: Array[int], t_gate: int) -> void:
	if world.bot_state == null:
		world.bot_state = FcBotState.new()
	var state: FcBotState = world.bot_state
	var got := state.begin(world, players, minds, tick)
	var coasts := int(got[0]) if not got.is_empty() else 0
	if got.is_empty():
		for i in players.size():
			var made := FcBots.think_begin(game, players[i], minds[i], tick, tick_rate)
			if made.is_empty():
				pending.append(i)
			else:
				out[i] = made
		return
	var native: Object = FcRosterSetup.begin(got, world, players, minds, tick, tick_rate) if batch_setup else null
	if native != null:
		var thinking: Array[int] = native.thinking()
		_setting.append_array(thinking)
		pending.append_array(thinking)
		_table_coasting = native.coasting()
		_table_firing = native.firing() if FcBots.recoil_compensation else _no_rows
		if not _table_firing.is_empty():
			_recoil = FcRosterSetup.recoil(native, players, minds, _table_firing)
			_table_firing = native.firing()
	else:
		_begin_rows(game, world, batch_setup, players, minds, tick, tick_rate, out, pending, got)
	if t_gate != 0: FcFrameProbe.lap(&"bt_gate", t_gate)
	if not _setting.is_empty():
		_setup_all(game, world, players, minds)
	if coasts == 0:
		return
	var t_coast := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	if not state.coast(_table_coasting, _table_firing, _recoil, tick, tick_rate, out):
		for i in _table_coasting:
			out[i] = FcBots.think_begin(game, players[i], minds[i], tick, tick_rate)
	if t_coast != 0: FcFrameProbe.lap(&"bt_coast", t_coast)


## [method _begin_resident]'s walk over [param got], the bot table's answer, in script.
static func _begin_rows(game: Object, world: FcBots.World, batch_setup: bool, players: Array[FcPlayer], minds: Array[FcBots.Mind],
		tick: int, tick_rate: float, out: Array[Array], pending: Array[int], got: PackedFloat64Array) -> void:
	var state: FcBotState = world.bot_state
	var coasts := int(got[0])
	var fires := int(got[1])
	for k in range(2 + coasts + fires, got.size(), 3):
		var i := int(got[k])
		var bot: FcPlayer = players[i]
		var mind: FcBots.Mind = minds[i]
		var early: Array[Object]
		if bot == null:
			early = FcBots.think_begin(game, bot, mind, tick, tick_rate)
		else:
			mind.recoil_comp = Vector2(got[k + 1], got[k + 2])
			if batch_setup:
				early = FcBots.brain_ready(game, bot, mind, tick, tick_rate, world)
				if early.is_empty():
					_setting.append(i)
			else:
				early = FcBots.think_setup(game, bot, mind, tick, tick_rate, world)
		if early.is_empty():
			pending.append(i)
		else:
			out[i] = early
			state.stop(i)
	_table_coasting.resize(coasts)
	for k in coasts:
		_table_coasting[k] = int(got[2 + k])
	_table_firing.clear()
	if FcBots.recoil_compensation:
		for k in fires:
			var i := int(got[2 + coasts + k])
			if players[i].arsenal == null:
				continue
			var recoil_row := FcBots.recoil_row(players[i], FcBots.recoil_share(minds[i]))
			if not recoil_row.is_empty():
				_table_firing.append(i)
				_recoil.append_array(recoil_row)


## The [FcBotState] [method begin_all] worked [param tick] through, which finishes it too; null when it held no row for these bots.
static func state_at(game: Object, tick: int) -> FcBotState:
	var state: FcBotState = FcBots.world_this_tick(game, tick).bot_state
	return state if state != null and state.holds(tick) else null


## The rest of [method FcBots.think_setup] for the bots [method begin_all] made or kept the brains of ([member _setting]), in gs-sim;
## bot by bot when a bot has no contact row yet. Nothing these write is read by another bot's setup.
static func _setup_all(game: Object, world: FcBots.World, players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> void:
	var t_setup := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var contacts: FcBotContacts = world._native_contacts
	var t: GSBotContactTable = world.table() if contacts.setup_ready(world) else null
	var native: Object = FcRosterSetup.ready() if t != null else null
	if native == null or not _setup_native(native, game, world, contacts, t, players, minds):
		for i in _setting:
			FcBots.setup_kept(world, players[i], minds[i])
			FcBots.setup_rest(world, players[i], minds[i])
	if t_setup != 0: FcFrameProbe.lap(&"bt_setup", t_setup)


## [method _setup_all] with the loops over the bots in gs-sim; false, with nothing done, when a bot has no contact row.
static func _setup_native(native: Object, game: Object, world: FcBots.World, contacts: FcBotContacts, t: GSBotContactTable,
		players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> bool:
	var base := FcBots.settings_base(world, game)
	if not native.gather(minds, players, _setting, t._index, world.plan_gen):
		return false
	_setup_ids = native.ids()
	_setup_rows = native.rows()
	_setup_flags = native.flags()
	_run_plan(world, contacts, t, base.revision, players, minds)
	var hops := contacts.setup_views(_setup_rows, native.turns(), native.last(), FcBots.TELEPORT_JUMP)
	if hops.size() == _setting.size():
		native.done(minds, _setting, hops, t.views, world)
		return true
	GSLog.error(CHANNEL, "FcBotCoast: GSSimBotContacts.setup_views declined these bots; they are set up in script")
	for i in _setting:
		FcBots.setup_view(world, players[i], minds[i])
	return true


## Runs the brain steps gs-sim's plan names for the setting bots, from their [member _setup_ids], [member _setup_rows] and
## [member _setup_flags].
static func _run_plan(world: FcBots.World, contacts: FcBotContacts, t: GSBotContactTable, revision: int,
		players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> void:
	var n := _setting.size()
	var objective := world.objective
	var roles := objective != null and objective.active
	var acts := contacts.setup_plan(_setup_ids, _setup_rows, _setup_flags, world.plan_epoch, revision, roles)
	if acts.size() != n:
		for k in n:
			var bot: FcPlayer = players[_setting[k]]
			FcBots.setup_kept(world, bot, minds[_setting[k]])
			FcBots.setup_objective(world, bot, minds[_setting[k]], t.teams[_setup_rows[k]])
		world.plan_epoch += 1
		return
	planned += n
	if acts.count(0) == n:
		return
	for k in n:
		var a := acts[k]
		if a == 0:
			continue
		var mind: FcBots.Mind = minds[_setting[k]]
		if (a & 1) != 0:
			world.brains[_setup_ids[k]] = mind.brain
		if (a & 2) != 0 and mind.settings != null:
			var _resynced := mind.settings.sync()
		if (a & 4) != 0:
			var _role := objective.assign(_setup_ids[k], t.teams[_setup_rows[k]], mind.brain.settings.profile, mind.persona_bias)

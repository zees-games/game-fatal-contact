extends RefCounted
## The bots' begin pass with the coasting bots in one gs-sim call ([code]GSSimBotCoast[/code]): views and recoil turns bit for bit
## [method FcBots._coast] / [method FcBots.recoil_preview] (headless_botthreads). With [member FcBotContacts.setup] the thinking
## bots' brain plan and views are gs-sim calls too. Off, or without the library, every bot takes [method FcBots.think_begin].

const FcBots := preload("fc_bots.gd")
const FcBotContacts := preload("fc_bot_contacts.gd")
const FcBotState := preload("fc_bot_state.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayer := preload("fc_player.gd")
const FcRosterSetup := preload("fc_roster_setup.gd")
const CHANNEL := "fc.bots"

## Whether the coasting bots go through gs-sim in one call a tick (cvar [code]bot_coast_native[/code]).
static var enabled := true
## Coasting bots worked natively since start (the suites read it to know the native path ran).
static var batched := 0
## Thinking bots whose brain steps gs-sim's plan named since start (the suites read it to know the plan ran).
static var planned := 0
## Whether [method begin_all] finds the coasting bots from the bots' schedule columns in one gate call (gs-bot's
## GSBotScheduleColumns, native in gs-sim's [code]bot_schedule[/code]) rather than bot by bot with [method FcBots.coasts_now]
## (cvar [code]bot_schedule_columns[/code]; the same commands either way).
static var columns := true
## gs-bot's API level with GSBotScheduleColumns.
const COLS_LEVEL := 57
const _COLS_PATH := "res://addons/gs_bot/core/gs_bot_schedule_columns.gd"
## Whether [method _begin_columns] takes the coasting and the thinking rows from one split gate call
## ([method GSBotScheduleColumns.gate_split], gs-bot [constant SPLIT_LEVEL]) and walks each list alone, rather than every
## row against the coasting answer (cvar [code]bot_gate_split[/code]; the same commands either way).
static var split := true
## gs-bot's API level with GSBotScheduleColumns.gate_split.
const SPLIT_LEVEL := 60
## 1 when gs-bot has the split gate, 0 not, -1 not asked yet.
static var _split_known := -1
## Ticks [method _begin_columns] took from the split gate since start (the suites read it to know the split ran).
static var split_gated := 0
## The schedule row of each bot's player id, from the last repack ([method _begin_columns]).
static var _row_of: Dictionary[int, int] = {}
## This tick's woken bots as schedule rows: they think whatever their schedule says.
static var _skip := PackedInt32Array()
## Ticks [method begin_all] gated from the columns since start (the suites read it to know the columns ran).
static var gated := 0

static var _native: Object
## [method begin_all]'s coasting and firing bot indices and its fault fields, reused call to call (main thread).
static var _coasting: Array[int] = []
static var _firing: Array[int] = []
## The same rows for [method _begin_resident]'s call.
static var _table_coasting := PackedInt32Array()
static var _table_firing := PackedInt32Array()
static var _fault: Dictionary[String, int] = {}
## [method begin_all]'s rows for gs-sim, reused call to call (main thread).
static var _views := PackedFloat32Array()
static var _steps := PackedInt64Array()
static var _recoil := PackedFloat64Array()
## The thinking bots whose views gs-sim sets up: index, table row, turn (1 or 0, yaw, pitch) and last position.
static var _setting: Array[int] = []
static var _setup_rows := PackedInt32Array()
static var _setup_turn := PackedFloat64Array()
static var _setup_last := PackedVector3Array()
## The setting bots' player ids and plan input bits (see [method FcBotContacts.setup_plan]).
static var _setup_ids := PackedInt32Array()
static var _setup_flags := PackedByteArray()
## The schedule columns, one row per bot of [member _cols_minds] (see [method pack_row]); the tick they were last gated at, so a tick that skipped
## them (or other bots) repacks them from the minds. Loaded by path once gs-bot is at [constant COLS_LEVEL]: an older shell's gs-bot has no
## GSBotScheduleColumns and coasts bot by bot (the class name would not parse there).
static var _cols: Variant = null
static var _cols_known := -1
static var _cols_minds: Array[FcBots.Mind] = []
static var _cols_tick := -1
## The coasting bots' views from the gate, two per bot of [member _coasting]; no views for a recoil-only step.
static var _gated_views := PackedFloat64Array()
static var _no_views := PackedFloat32Array()
static var _no_rows := PackedInt32Array()
static var _no_steps := PackedInt64Array()
static var _no_views_answer := PackedFloat64Array()


## The native coaster, or null (off, or no gs-sim with the [code]bot_coast[/code] module).
static func native() -> Object:
	if not enabled or not GSSim.has(&"bot_coast"):
		return null
	if _native == null:
		_native = ClassDB.instantiate(GSSim.MODULES.get(&"bot_coast", &""))  # perf-lint: allow dynamic_call made once; MODULES.get keeps an older gs-sim parsing
	return _native


## [method FcBots.think_begin] for each of [param players]: commands into [param out] for the bots that coast (or
## have no body), the index into [param pending] for the ones whose brain runs. Bots that do not coast are set up in
## turn as the script does; the coasting ones are gathered and worked by [param coast] in one call.
static func begin_all(coast: Object, game: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind], tick: int,
		tick_rate: float, out: Array[Array], pending: Array[int]) -> void:
	var t_gate := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var world := FcBots.world_this_tick(game, tick)
	var coasting := _coasting
	var firing := _firing
	coasting.clear()
	firing.clear()
	_views.clear()
	_steps.clear()
	_recoil.clear()
	_setting.clear()
	var batch_setup := FcBotContacts.setup and world._native_contacts.sim() != null
	if FcBotState.on():
		_cols_tick = -1
		_begin_resident(game, world, batch_setup, players, minds, tick, tick_rate, out, pending, t_gate)
		return
	if world.bot_state != null:
		(world.bot_state as FcBotState).let_go()
	if columns_on():
		_begin_columns(coast, game, world, batch_setup, players, minds, tick, tick_rate, out, pending)
		return
	_cols_tick = -1
	for i in players.size():
		var bot: FcPlayer = players[i]
		var mind: FcBots.Mind = minds[i]
		if bot == null or not FcBots.coasts_now(world, bot, mind, tick):
			var early: Array[Object]
			if bot == null:
				early = FcBots.think_begin(game, bot, mind, tick, tick_rate)
			elif batch_setup:
				early = FcBots.brain_ready(game, bot, mind, tick, tick_rate, world)
				if early.is_empty():
					_setting.append(i)
			else:
				early = FcBots.think_setup(game, bot, mind, tick, tick_rate, world)
			if early.is_empty():
				pending.append(i)
			else:
				out[i] = early
			continue
		coasting.append(i)
		_views.append(mind.view_from.x)
		_views.append(mind.view_from.y)
		_views.append(mind.view_to.x)
		_views.append(mind.view_to.y)
		_steps.append(tick - mind.last_think_tick)
		_steps.append(mind.every)
		mind.recoil_comp = Vector2.ZERO
		var last_fire := mind.last_fire
		if FcBots.recoil_compensation and last_fire != null \
				and (last_fire.buttons & GSWeaponCommand.BUTTON_ATTACK) != 0 and bot.arsenal != null:
			var row := FcBots.recoil_row(bot, FcBots.recoil_share(mind))
			if not row.is_empty():
				firing.append(i)
				_recoil.append_array(row)
	if t_gate != 0: FcFrameProbe.lap(&"bt_gate", t_gate)
	if not _setting.is_empty():
		_setup_all(game, world, players, minds)
	if coasting.is_empty():
		return
	var t_coast := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var got: PackedFloat64Array = coast.step(_views, _steps, _recoil, tick, tick_rate)
	if got.size() != (coasting.size() + firing.size()) * 2:
		_fault["values"] = got.size()
		_fault["bots"] = coasting.size()
		_fault["recoil_rows"] = firing.size()
		GSLog.error(CHANNEL, "FcBotCoast: GSSimBotCoast.step gave the wrong number of values; these bots coast in script", _fault)
		for i in coasting:
			out[i] = FcBots.think_begin(game, players[i], minds[i], tick, tick_rate)
		return
	for k in coasting.size():
		var i := coasting[k]
		out[i] = FcBots.coast_pair(minds[i], got[k * 2], got[k * 2 + 1])
	var base := coasting.size() * 2
	for k in firing.size():
		var i := firing[k]
		FcBots.recoil_turn(minds[i], out[i], Vector2(got[base + k * 2], got[base + k * 2 + 1]))
	batched += coasting.size()
	if t_coast != 0: FcFrameProbe.lap(&"bt_coast", t_coast)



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


## The [FcBotState] [method begin_all] worked [param tick] through, which finishes it too; null when script did.
static func state_at(game: Object, tick: int) -> FcBotState:
	var state: FcBotState = FcBots.world_this_tick(game, tick).bot_state
	return state if state != null and state.holds(tick) else null


## Whether [method begin_all] gates from the schedule columns: cvar [member columns] and a gs-bot that has them.
static func columns_on() -> bool:
	if _cols_known < 0:
		_cols_known = 1 if GSAddonApi.build_level("gs_bot") >= COLS_LEVEL and ResourceLoader.exists(_COLS_PATH) else 0
		if _cols_known == 1:
			_cols = (load(_COLS_PATH) as GDScript).new()
	return columns and _cols_known == 1


## Row [param i] of the schedule columns from [param mind]: what [method FcBots._coasts] reads but the tick and the woken set.
static func pack_row(i: int, mind: FcBots.Mind) -> void:
	var ticks := mind.every if mind.coasting and mind.last_move != null and mind.brain != null and mind.ride == null \
			and mind.throw_stage == 0 else 0
	_cols.set_row(i, ticks, mind.last_think_tick, mind.view_from, mind.view_to)  # perf-lint: allow dynamic_call level-gated by path so an older gs-bot parses


## After [method FcBots.think_finish] of the bot at [param i] at [param tick] (FcBotThreads): its new schedule into the
## columns, when [method begin_all] gated this tick from them.
static func thought(i: int, mind: FcBots.Mind, tick: int) -> void:
	if tick == _cols_tick:
		pack_row(i, mind)


## Lets go of the minds the columns are packed for. A static that keeps them keeps their world alive at exit; the next pass repacks.
static func release() -> void:
	_cols_minds.clear()
	_cols_tick = -1


## [method begin_all] with the coasting bots found in one [method GSBotScheduleColumns.gate] call. The columns carry each
## bot's schedule from its last think ([method thought]); a woken bot, a bot with no body and every bot that does not coast
## go [method begin_all]'s script way, and a bot that ends there without a think has its row packed from its mind again.
static func _begin_columns(coast: Object, game: Object, world: FcBots.World, batch_setup: bool, players: Array[FcPlayer],
		minds: Array[FcBots.Mind], tick: int, tick_rate: float, out: Array[Array], pending: Array[int]) -> void:
	var t_gate := FcFrameProbe.lap_start()
	if tick != _cols_tick + 1 or minds != _cols_minds:
		_cols.reset(minds.size())  # perf-lint: allow dynamic_call level-gated by path so an older gs-bot parses; on a repack
		for i in minds.size():
			pack_row(i, minds[i])
		_cols_minds.assign(minds)
		_row_of.clear()
		for i in players.size():
			if players[i] != null:
				_row_of[players[i].player_id] = i
	_cols_tick = tick
	if FcBots.coasting_on() and split_on():
		_begin_split(coast, game, world, batch_setup, players, minds, tick, tick_rate, out, pending, t_gate)
		return
	var coasting := _coasting
	var firing := _firing
	var views := _gated_views
	views.clear()
	var got := _no_views_answer
	if FcBots.coasting_on():
		got = _cols.gate(tick)  # perf-lint: allow dynamic_call level-gated by path so an older gs-bot parses; once a tick
		gated += 1
	var next := 0
	var row := int(got[0]) if got.size() > 0 else -1
	for i in players.size():
		var bot: FcPlayer = players[i]
		var mind: FcBots.Mind = minds[i]
		var coasts := i == row
		if coasts:
			views.append(got[next + 1])
			views.append(got[next + 2])
			next += 3
			row = int(got[next]) if next < got.size() else -1
			if bot == null or world.woken.has(bot.player_id):
				coasts = false
				views.resize(views.size() - 2)
		if not coasts:
			var early: Array[Object]
			if bot == null:
				early = FcBots.think_begin(game, bot, mind, tick, tick_rate)
			elif batch_setup:
				early = FcBots.brain_ready(game, bot, mind, tick, tick_rate, world)
				if early.is_empty():
					_setting.append(i)
			else:
				early = FcBots.think_setup(game, bot, mind, tick, tick_rate, world)
			if early.is_empty():
				pending.append(i)
			else:
				out[i] = early
				pack_row(i, mind)
			continue
		coasting.append(i)
		mind.recoil_comp = Vector2.ZERO
		var last_fire := mind.last_fire
		if FcBots.recoil_compensation and last_fire != null \
				and (last_fire.buttons & GSWeaponCommand.BUTTON_ATTACK) != 0 and bot.arsenal != null:
			var recoil_row := FcBots.recoil_row(bot, FcBots.recoil_share(mind))
			if not recoil_row.is_empty():
				firing.append(i)
				_recoil.append_array(recoil_row)
	_finish_columns(coast, game, world, players, minds, tick, tick_rate, out, t_gate)


## Whether [method _begin_columns] takes its rows from the split gate: cvar [member split] and a gs-bot that has it.
static func split_on() -> bool:
	if _split_known < 0:
		_split_known = 1 if GSAddonApi.build_level("gs_bot") >= SPLIT_LEVEL else 0
	return split and _split_known == 1


## [method _begin_columns] from one [method GSBotScheduleColumns.gate_split] call: the thinking rows (woken bots among them)
## set up in row order as the script does, then the coasting rows gathered for [method _finish_columns]; the same commands,
## brain slots and pending order as the row-by-row walk.
static func _begin_split(coast: Object, game: Object, world: FcBots.World, batch_setup: bool, players: Array[FcPlayer],
		minds: Array[FcBots.Mind], tick: int, tick_rate: float, out: Array[Array], pending: Array[int], t_gate: int) -> void:
	_skip.clear()
	for id: int in world.woken:
		var r: int = _row_of.get(id, -1)
		if r < 0 or r >= players.size() or players[r] == null or players[r].player_id != id:
			r = -1
			for i in players.size():
				if players[i] != null and players[i].player_id == id:
					r = i
					break
		if r >= 0:
			_skip.append(r)
	var got: PackedFloat64Array = _cols.gate_split(tick, _skip)  # perf-lint: allow dynamic_call level-gated by path so an older gs-bot parses; once a tick
	split_gated += 1
	gated += 1
	var views := _gated_views
	views.clear()
	var coasts := int(got[0]) if not got.is_empty() else 0
	for k in range(1 + coasts * 3, got.size()):
		var i := int(got[k])
		var bot: FcPlayer = players[i]
		var mind: FcBots.Mind = minds[i]
		var early: Array[Object]
		if bot == null:
			early = FcBots.think_begin(game, bot, mind, tick, tick_rate)
		elif batch_setup:
			early = FcBots.brain_ready(game, bot, mind, tick, tick_rate, world)
			if early.is_empty():
				_setting.append(i)
		else:
			early = FcBots.think_setup(game, bot, mind, tick, tick_rate, world)
		if early.is_empty():
			pending.append(i)
		else:
			out[i] = early
			pack_row(i, mind)
	for k in coasts:
		var i := int(got[1 + k * 3])
		var bot: FcPlayer = players[i]
		var mind: FcBots.Mind = minds[i]
		if bot == null:
			# No body: its commands as the script hands them (never a brain, so never pending).
			out[i] = FcBots.think_begin(game, bot, mind, tick, tick_rate)
			pack_row(i, mind)
			continue
		views.append(got[2 + k * 3])
		views.append(got[3 + k * 3])
		_coasting.append(i)
		mind.recoil_comp = Vector2.ZERO
		var last_fire := mind.last_fire
		if FcBots.recoil_compensation and last_fire != null \
				and (last_fire.buttons & GSWeaponCommand.BUTTON_ATTACK) != 0 and bot.arsenal != null:
			var recoil_row := FcBots.recoil_row(bot, FcBots.recoil_share(mind))
			if not recoil_row.is_empty():
				_firing.append(i)
				_recoil.append_array(recoil_row)
	_finish_columns(coast, game, world, players, minds, tick, tick_rate, out, t_gate)


## The end of [method _begin_columns]: the gate lap closed, the thinking bots' batched setup, then the coasting bots'
## commands from the gated views ([member _gated_views]) and their recoil turns in one coast call.
static func _finish_columns(coast: Object, game: Object, world: FcBots.World, players: Array[FcPlayer],
		minds: Array[FcBots.Mind], tick: int, tick_rate: float, out: Array[Array], t_gate: int) -> void:
	var coasting := _coasting
	var firing := _firing
	var views := _gated_views
	FcFrameProbe.lap(&"bt_gate", t_gate)
	if not _setting.is_empty():
		_setup_all(game, world, players, minds)
	if coasting.is_empty():
		return
	var t_coast := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var turns := _no_views_answer
	if not firing.is_empty():
		turns = coast.step(_no_views, _no_steps, _recoil, tick, tick_rate)
		if turns.size() != firing.size() * 2:
			_fault["values"] = turns.size()
			_fault["bots"] = 0
			_fault["recoil_rows"] = firing.size()
			GSLog.error(CHANNEL, "FcBotCoast: GSSimBotCoast.step gave the wrong number of values; these bots coast in script", _fault)
			for i in coasting:
				out[i] = FcBots.think_begin(game, players[i], minds[i], tick, tick_rate)
			return
	for k in coasting.size():
		var i := coasting[k]
		out[i] = FcBots.coast_pair(minds[i], views[k * 2], views[k * 2 + 1])
	for k in firing.size():
		var i := firing[k]
		FcBots.recoil_turn(minds[i], out[i], Vector2(turns[k * 2], turns[k * 2 + 1]))
	batched += coasting.size()
	if t_coast != 0: FcFrameProbe.lap(&"bt_coast", t_coast)


## The rest of [method FcBots.think_setup] for the bots [method begin_all] made or kept the brains of ([member _setting]): the
## brain steps gs-sim's plan names and the objectives in turn, then every view and teleport test in one gs-sim call; in script,
## bot by bot, when this tick's table is not gs-sim's or it declines. Nothing these write is read by another bot's setup.
static func _setup_all(game: Object, world: FcBots.World, players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> void:
	var t_setup := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var contacts: FcBotContacts = world._native_contacts
	var t: GSBotContactTable = world.table() if contacts.setup_ready(world) else null
	var n := _setting.size()
	var native: Object = FcRosterSetup.ready() if t != null else null
	if native != null and _setup_native(native, game, world, contacts, t, players, minds):
		if t_setup != 0: FcFrameProbe.lap(&"bt_setup", t_setup)
		return
	_setup_rows.resize(n)
	for k in n:
		_setup_rows[k] = t.row_of((players[_setting[k]] as FcPlayer).player_id) if t != null else -1
		if _setup_rows[k] < 0:
			t = null
	if t == null:
		for i in _setting:
			FcBots.setup_kept(world, players[i], minds[i])
			FcBots.setup_rest(world, players[i], minds[i])
		if t_setup != 0: FcFrameProbe.lap(&"bt_setup", t_setup)
		return
	_setup_brains(game, world, contacts, t, players, minds)
	_setup_turn.resize(n * 3)
	_setup_last.resize(n)
	for k in n:
		var bot: FcPlayer = players[_setting[k]]
		var mind: FcBots.Mind = minds[_setting[k]]
		if mind.recoil_comp != Vector2.ZERO and bot.controller != null:
			_setup_turn[k * 3] = 1.0
			_setup_turn[k * 3 + 1] = bot.controller.state.yaw + mind.recoil_comp.x
			_setup_turn[k * 3 + 2] = bot.controller.state.pitch + mind.recoil_comp.y
		else:
			_setup_turn[k * 3] = 0.0
		_setup_last[k] = mind.last_position if mind.ride == null else Vector3.INF
	var hops := contacts.setup_views(_setup_rows, _setup_turn, _setup_last, FcBots.TELEPORT_JUMP)
	if hops.size() != n:
		GSLog.error(CHANNEL, "FcBotCoast: GSSimBotContacts.setup_views declined these bots; they are set up in script")
		for i in _setting:
			FcBots.setup_view(world, players[i], minds[i])
	else:
		for k in n:
			FcBots.setup_done(world, minds[_setting[k]], t.views[_setup_rows[k]], hops[k] != 0)
	if t_setup != 0: FcFrameProbe.lap(&"bt_setup", t_setup)


## [method FcBots.setup_kept] and [method FcBots.setup_objective] for the setting bots at [member _setup_rows] of [param t], in
## turn, each step only where gs-sim's plan says it is not already done; every step when it declines (the plan then starts over).
static func _setup_brains(game: Object, world: FcBots.World, contacts: FcBotContacts, t: GSBotContactTable,
		players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> void:
	var n := _setting.size()
	var base := FcBots.settings_base(world, game)
	var gen := world.plan_gen
	_setup_ids.resize(n)
	_setup_flags.resize(n)
	for k in n:
		var mind: FcBots.Mind = minds[_setting[k]]
		_setup_ids[k] = (players[_setting[k]] as FcPlayer).player_id
		var fresh := 0
		if mind.brain != mind.plan_brain or mind.plan_gen != gen:
			fresh = 1
			mind.plan_brain = mind.brain
			mind.plan_gen = gen
			mind.plan_sync = 2 if mind.settings != null and mind.settings_gen != gen else 0
		_setup_flags[k] = fresh | mind.plan_sync
	_run_plan(world, contacts, t, base.revision, players, minds)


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


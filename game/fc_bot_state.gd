extends RefCounted
## The bots' beat state (fc_bot_beat.gd) held in gs-sim ([code]GSSimBotTable[/code]): the table finds the bots that sit a tick out, works
## their commands and closes every think; script hands over a think's decision once and copies answers into the bots' command pairs.
## One per game ([member FcBots.World.bot_state]); [method FcBots.Mind.take_back] lets script carry on at any tick (headless_botthreads).

const FcBotCommands := preload("fc_bot_commands.gd")
const FcBots := preload("fc_bots.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayer := preload("fc_player.gd")
const FcWalkTold := preload("fc_walk_told.gd")
const CHANNEL := "fc.bots"

## Whether the bots' beat state lives in gs-sim (cvar [code]bot_state_native[/code]); the same commands either way.
static var resident := true
## Ticks the table worked since start (the suites read it to know the native path ran).
static var native_ticks := 0

## GSSimBotTable's decision flags and row sizes (gs-sim's gs-sim-bots/src/table.rs).
const COASTS := 1
const LIMITS := 2
const THROWS := 4
const MASKED := 8
const RELEASED := 16
const RECOILS := 32
const TIERED := 64
const ENGAGED := 128
const IDLE := 256
const ROOTED := 512
const INTS := 6
const FLOATS := 9
const TURNED := 5
## A tick no tick follows, so the next one hands every bot over again.
const _NO_TICK := -2

var _table: Object = null
var _tick: int = _NO_TICK
## [member FcBots.Mind.takes] when the bots were handed over: a mind taken back since makes the next tick hand over again.
var _takes: int = -1
var _players: Array[FcPlayer] = []
var _minds: Array[FcBots.Mind] = []
var _ints := PackedInt64Array()
var _floats := PackedFloat64Array()
var _recoil := PackedFloat64Array()
## This tick's gs-sim think tier (null: beats are picked in script) and its inputs per decision.
var _tier: Object = null
var _at := PackedVector3Array()
var _seeds := PackedInt64Array()
var _woken := PackedInt32Array()
var _commands := FcBotCommands.new()
## The player table [member _table] tells each weapon command it makes ([FcWalkTold]).
var _told_to: Object = null


## The gs-sim tier this tick's beats may come from, for the bot table; null when tiers are off or run in script.
static func native_tiers() -> Object:
	if not FcBots._tier_on or not FcBots.tier_schedule or not FcBots.tiers.is_on() or not bool(FcBots.tiers.get(&"_use")):  # perf-lint: allow dynamic_call once a tick
		return null
	return FcBots.tiers.get(&"_native")  # perf-lint: allow dynamic_call once a tick


## Whether the table is used: the cvar, gs-sim's [code]bot_table[/code] module, and one kept command pair per bot
## ([member FcBots.reuse_commands]; the table writes only what changed into it).
static func on() -> bool:
	return resident and FcBots.reuse_commands and GSSim.has(&"bot_table")


func _init() -> void:
	_table = ClassDB.instantiate(GSSim.MODULES.get(&"bot_table", &""))


## Whether the table holds the bots' state for [param tick].
func holds(tick: int) -> bool:
	return tick == _tick


## Which of the bots sit [param tick] out: GSSimBotTable.begin's answer ([coasting count, firing count, coasting rows, firing
## rows, then (row, recoil yaw, recoil pitch) per thinking row]). A tick that does not follow the last one, other bots
## or a mind taken back hands every bot over first. Empty (and nothing held) when the table declines.
func begin(world: FcBots.World, players: Array[FcPlayer], minds: Array[FcBots.Mind], tick: int) -> PackedFloat64Array:
	if tick != _tick + 1 or _takes != FcBots.Mind.takes or minds != _minds or players != _players:
		_hand_over(players, minds)
	_tick = tick
	_woken.clear()
	for id: int in world.woken:
		_woken.append(id)
	var got: PackedFloat64Array = _table.begin(tick, FcBots.coasting_on(), _woken, GSWeaponCommand.BUTTON_ATTACK)
	var bodies := int(got[0]) if got.size() >= 2 else 0
	var firing := int(got[1]) if got.size() >= 2 else 0
	if got.size() != 2 + bodies + firing + (players.size() - bodies) * 3:
		GSLog.error(CHANNEL, "FcBotState: GSSimBotTable.begin gave the wrong number of values; the bots play in script")
		let_go()
		return PackedFloat64Array()
	native_ticks += 1
	return got


## The bot at [param row] thinks every tick until its next decision (it stood still this tick, with no brain yet).
func stop(row: int) -> void:
	var _known: bool = _table.stop(row)


## The [param coasting] bots' commands into [param out], in [method begin]'s order: [param firing] are the rows whose recoil
## numbers are in [param recoil]. False (and nothing held) when the table declines.
func coast(coasting: PackedInt32Array, firing: PackedInt32Array, recoil: PackedFloat64Array, tick: int, tick_rate: float,
		out: Array[Array]) -> bool:
	var n := coasting.size()
	_tell()
	var got: PackedFloat64Array = _table.coast(tick, tick_rate, firing, recoil)
	if got.size() < n * 4 or (got.size() - n * 4) % 6 != 0:
		GSLog.error(CHANNEL, "FcBotState: GSSimBotTable.coast gave the wrong number of values; the bots play in script")
		FcWalkTold.to = null
		let_go()
		return false
	var native := _commands.roster.ready()
	if native != null and native.coast(got, coasting, _minds, out):
		return true
	for k in n:
		var pair := FcBots.pair_of(_minds[coasting[k]])
		var move: GSFpsCommand = pair[0]
		move.yaw = got[k * 4]
		move.pitch = got[k * 4 + 1]
		move.buttons = int(got[k * 4 + 2])
		(pair[1] as GSWeaponCommand).buttons = int(got[k * 4 + 3])
		out[coasting[k]] = pair
	# The rest of a command is as it was left, but for a bot whose held command is new.
	for at in range(n * 4, got.size(), 6):
		var fresh := FcBots.pair_of(_minds[coasting[int(got[at])]])
		(fresh[0] as GSFpsCommand).move = Vector2(got[at + 1], got[at + 2])
		var fire: GSWeaponCommand = fresh[1]
		fire.slot = int(got[at + 3])
		fire.yaw = got[at + 4]
		fire.pitch = got[at + 5]
	return true


## Has the table tell this tick's player table what it makes, or nobody.
func _tell() -> void:
	if _told_to != FcWalkTold.to:
		_told_to = FcWalkTold.to
		_table.tell_to(_told_to)


## Whether [method finish] has gs-sim write the commands.
func commands_ready() -> bool:
	_tier = native_tiers() if _table.has_method(&"finish_tiered") else null  # perf-lint: allow dynamic_call once a tick
	return _commands.ready(_table, _tier)


## [method FcBots.think_finish] of the [param pending] bots: script turns each intent into presses and picks the next beat, then
## the table keeps every decision and turns the views in one call.
func finish(game: Object, pending: Array[int], tick: int, tick_rate: float, out: Array[Array]) -> void:
	var n := pending.size()
	var players := _players
	var minds := _minds
	_ints.resize(n * INTS)
	_floats.resize(n * FLOATS)
	_recoil.clear()
	_tell()
	# An older gs-sim has the table without finish_tiered: its beats come from script.
	if commands_ready():
		if not _commands.act(_table, _tier, game, players, minds, pending, tick, tick_rate, out):
			_stand(pending, out)
		return
	_commands.synced = false
	_at.resize(n)
	_seeds.resize(n)
	for k in n:
		var i := pending[k]
		var bot: FcPlayer = players[i]
		var mind: FcBots.Mind = minds[i]
		FcBots.think_act(game, bot, mind, tick, tick_rate, _tier != null)
		var t_beat := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		_push(k, i, bot, mind, tick_rate)
		if t_beat != 0: FcFrameProbe.lap(&"ba_tail", t_beat)
	var t_tail := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var got: PackedFloat64Array
	if _tier == null:
		got = _table.finish(tick, tick_rate, _ints, _floats, FcBots.held_moves(), FcBots.held_fires(), _recoil)
	else:
		got = _table.finish_tiered(tick, tick_rate, _ints, _floats, FcBots.held_moves(), FcBots.held_fires(), _recoil,  # perf-lint: allow dynamic_call once a tick
				_tier, _at, _seeds, FcBots.think_floor, FcBots.think_floor_engaged)
	if got.size() != n * (TURNED if _tier == null else TURNED + 2):
		GSLog.error(CHANNEL, "FcBotState: GSSimBotTable.finish gave the wrong number of values; the bots play in script")
		for i in pending:
			if minds[i].held == _table:
				minds[i].take_back()
			if _tier != null:
				var lost: FcBots.Mind = minds[i]
				FcBots.schedule_tiered(players[i], lost, lost.t_world, lost.t_me, lost.t_intent, tick)
			out[i] = FcBots.think_tail(players[i], minds[i], tick, tick_rate)
		let_go()
		return
	for k in n:
		var mind: FcBots.Mind = minds[pending[k]]
		var pair := FcBots.pair_of(mind)
		var move: GSFpsCommand = pair[0]
		if _tier != null:
			# The mind's copy of the table's beat, for the paths that read it.
			var beat := n * TURNED + k * 2
			mind.every = int(got[beat])
			mind.coasting = mind.every > 1 and (_ints[k * INTS + 1] & ROOTED) == 0
			players[pending[k]].body_every = int(got[beat + 1])
		move.yaw = got[k * TURNED]
		move.pitch = got[k * TURNED + 1]
		if got[k * TURNED + 4] != 0.0 and (_ints[k * INTS + 1] & THROWS) != 0:
			# A throw that starts on a held-back turn keeps that view (see FcBots._turn_beat).
			mind.throw_view = Vector2(got[k * TURNED + 2], got[k * TURNED + 3])
			var fire: GSWeaponCommand = pair[1]
			fire.yaw = got[k * TURNED + 2]
			fire.pitch = got[k * TURNED + 3]
		mind.t_me = null
		mind.t_world = null
		mind.t_intent = null
		out[pending[k]] = pair
	if t_tail != 0: FcFrameProbe.lap(&"ba_tail", t_tail)


## The table declined the [param pending] bots' intents: they press nothing this tick, and script plays from the next.
func _stand(pending: Array[int], out: Array[Array]) -> void:
	GSLog.error(CHANNEL, "FcBotState: GSSimBotTable.act gave the wrong number of values; the bots play in script")
	FcBotCommands.enabled = false
	for i in pending:
		var pair := FcBots.pair_of(_minds[i])
		FcBots._clear(pair[0], pair[1])
		out[i] = pair
	let_go()


## Every bot's state back in its [FcBots.Mind], and none held: the script paths play from there.
func let_go() -> void:
	for mind: FcBots.Mind in _minds:
		if mind.held == _table:
			mind.take_back()
	_minds.clear()
	_players.clear()
	_tick = _NO_TICK


## One bot's decision as row [param k] of the finish call.
func _push(k: int, row: int, bot: FcPlayer, mind: FcBots.Mind, tick_rate: float) -> void:
	var pair := FcBots.pair_of(mind)
	var move: GSFpsCommand = pair[0]
	var fire: GSWeaponCommand = pair[1]
	var flags := 0
	if _tier != null:
		# gs-sim adds COASTS from the beat it picks, and drops MASKED and RELEASED when there is none.
		var intent: GSBotIntent = mind.t_intent
		flags = TIERED | MASKED
		if intent.state == &"dead":
			flags |= RELEASED
		if FcBots.engaged_person(mind.t_world, intent):
			flags |= ENGAGED
		if FcBots.idle_intent(intent):
			flags |= IDLE
		if mind.ride != null or mind.throw_stage != 0:
			flags |= ROOTED
		_at[k] = mind.t_me.position
		_seeds[k] = mind.seed
	elif mind.coasting:
		flags |= COASTS
		if FcBots.tiers_on():
			flags |= MASKED
			if mind.t_intent.state == &"dead":
				flags |= RELEASED
	var rate := 0.0
	if FcBots.coasting_on():
		flags |= LIMITS
		rate = mind.brain.settings.profile.turn_rate / tick_rate
	if FcBots.throws(mind):
		flags |= THROWS
	if FcBots.recoil_compensation and bot.arsenal != null and fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK):
		var recoil := FcBots.recoil_row(bot, FcBots.recoil_share(mind))
		if not recoil.is_empty():
			flags |= RECOILS
			_recoil.append_array(recoil)
	var i := k * INTS
	_ints[i] = row
	_ints[i + 1] = flags
	_ints[i + 2] = mind.every
	_ints[i + 3] = move.buttons
	_ints[i + 4] = fire.slot
	_ints[i + 5] = fire.buttons
	var f := k * FLOATS
	_floats[f] = move.move.x
	_floats[f + 1] = move.move.y
	_floats[f + 2] = move.yaw
	_floats[f + 3] = move.pitch
	_floats[f + 4] = fire.yaw
	_floats[f + 5] = fire.pitch
	_floats[f + 6] = mind.t_me.view_yaw
	_floats[f + 7] = mind.t_me.view_pitch
	_floats[f + 8] = rate


## Every bot's state from its mind into the table: on the first tick, and when the bots or the tick jumped.
func _hand_over(players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> void:
	let_go()
	_commands.synced = false
	_players.assign(players)
	_minds.assign(minds)
	var ids := PackedInt32Array()
	for bot: FcPlayer in players:
		ids.append(bot.player_id if bot != null else -1)
	_table.roster(ids)
	for i in minds.size():
		if players[i] == null:
			continue
		var mind: FcBots.Mind = minds[i]
		# A mind another game's table still has.
		if mind.held != null:
			mind.take_back()
		if _table.import_row(i, mind.beat_state(mind.brain != null and mind.ride == null and mind.throw_stage == 0)):
			mind.held = _table
			mind.held_id = ids[i]
	_takes = FcBots.Mind.takes

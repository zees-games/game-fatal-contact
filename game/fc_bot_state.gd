extends RefCounted
## The bots' beat state (fc_bot_beat.gd) held in gs-sim ([code]GSSimBotTable[/code]): the table finds the bots that sit a tick out, works
## their commands and closes every think; script hands over a think's decision once and copies answers into the bots' command pairs.
## One per game ([member FcBots.World.bot_state]); [method FcBots.Mind.take_back] lets script carry on at any tick (headless_botthreads).

const FcBotCommands := preload("fc_bot_commands.gd")
const FcBots := preload("fc_bots.gd")
const FcPlayer := preload("fc_player.gd")
const FcWalkTold := preload("fc_walk_told.gd")
const CHANNEL := "fc.bots"

## Ticks the table worked since start (the suites read it to know the native path ran).
static var native_ticks := 0

## A tick no tick follows, so the next one hands every bot over again.
const _NO_TICK := -2

var _table: Object = null
var _tick: int = _NO_TICK
## [member FcBots.Mind.takes] when the bots were handed over: a mind taken back since makes the next tick hand over again.
var _takes: int = -1
var _players: Array[FcPlayer] = []
var _minds: Array[FcBots.Mind] = []
## This tick's gs-sim think tier; null when the tiers are off.
var _tier: Object = null
var _woken := PackedInt32Array()
var _commands := FcBotCommands.new()
## The player table [member _table] tells each weapon command it makes ([FcWalkTold]).
var _told_to: Object = null


## The gs-sim tier this tick's beats may come from, for the bot table; null when tiers are off.
static func native_tiers() -> Object:
	if not FcBots._tier_on or not FcBots.tiers.is_on():
		return null
	return FcBots.tiers.get(&"_native")  # perf-lint: allow dynamic_call once a tick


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
		GSLog.error(CHANNEL, "FcBotState: GSSimBotTable.begin gave the wrong number of values; the bots press nothing this tick")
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
		GSLog.error(CHANNEL, "FcBotState: GSSimBotTable.coast gave the wrong number of values; the bots press nothing this tick")
		FcWalkTold.to = null
		let_go()
		return false
	var native := _commands.roster.ready()
	if native == null or not native.coast(got, coasting, _minds, out):
		GSLog.error(CHANNEL, "FcBotState: GSSimRosterBots.coast took no command; the bots press nothing this tick")
		FcWalkTold.to = null
		let_go()
		return false
	return true


## Has the table tell this tick's player table what it makes, or nobody.
func _tell() -> void:
	if _told_to != FcWalkTold.to:
		_told_to = FcWalkTold.to
		_table.tell_to(_told_to)


## Closes the thinks of the [param pending] bots: gs-sim turns each intent into presses, picks the next beat (from the
## tiers, or from who is near with them off) and turns the views in one call.
func finish(game: Object, pending: Array[int], tick: int, tick_rate: float, out: Array[Array]) -> void:
	_tell()
	if not _commands.act(_table, native_tiers(), game, _players, _minds, pending, tick, tick_rate, out):
		_stand(pending, out)


## The table declined the [param pending] bots' intents: they press nothing this tick and are handed over again on the next.
func _stand(pending: Array[int], out: Array[Array]) -> void:
	GSLog.error(CHANNEL, "FcBotState: gs-sim took no intent; the bots press nothing this tick")
	for i in pending:
		out[i] = FcBots.stand(_minds[i])
	let_go()


## Every bot's state back in its [FcBots.Mind], and none held: the next tick hands them over again.
func let_go() -> void:
	for mind: FcBots.Mind in _minds:
		if mind.held == _table:
			mind.take_back()
	_minds.clear()
	_players.clear()
	_tick = _NO_TICK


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
		mind.out = FcBots.pair_of(mind)
		if _table.import_row(i, mind.beat_state(mind.brain != null and mind.ride == null and mind.throw_stage == 0)):
			mind.held = _table
			mind.held_id = ids[i]
	_takes = FcBots.Mind.takes

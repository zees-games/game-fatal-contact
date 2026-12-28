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

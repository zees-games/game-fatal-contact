extends RefCounted
## The bots' beat state (fc_bot_beat.gd) held in gs-sim ([code]GSSimBotTable[/code]): the table finds the bots that sit a tick out, works
## their commands and closes every think; script hands over a think's decision once and copies answers into the bots' command pairs.
## One per game ([member FcBots.World.bot_state]); [method FcBots.Mind.take_back] lets script carry on at any tick (headless_botthreads).

const FcBotCommands := preload("fc_bot_commands.gd")
const FcBots := preload("fc_bots.gd")
const FcPlayer := preload("fc_player.gd")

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


func _init() -> void:
	_table = ClassDB.instantiate(GSSim.MODULES.get(&"bot_table", &""))

extends "fc_bot_guns.gd"

## What the game does about a bot that is not playing its intent: one held still is not stranded. gs-sim's push steers
## the intents (`GSSimRosterBots`).

const FcSideLoops := preload("fc_side_loops.gd")

static var _chores: Object = null


## A bot held still (a countdown, the match end, an admin's freeze) pushes and does not move: twice a second its brain
## forgets that, or every held bot reported itself stranded and was respawned under the match-end scoreboard.
# native-twin: GSSimFcChores.rest_held
static func rest_held(players: Array[FcPlayer], minds: Array[Mind], tick: int, tick_rate: int) -> void:
	if tick % maxi(1, tick_rate >> 1) != 0:
		return
	if _chores == null:
		_chores = FcSideLoops.make_native(&"GSSimFcChores", &"rest_held")
	if _chores != null:
		_chores.rest_held(players, minds)

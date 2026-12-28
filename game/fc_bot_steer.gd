extends "fc_bot_guns.gd"

## What the game changes in a brain's intent before it becomes a command: a stranded bot goes back to a spawn, and a surf ride
## steers itself. Both ask the engine or the game, so they stay in script when gs-sim presses the buttons (FcBotCommands).

const FcNativePhases := preload("fc_native_phases.gd")


## gs-bot 0.1.32: a bot stuck on an island with no way off (a surf map with no ride cache) goes back to a spawn. The brain reports again every bot_stranded_sec if that did not free it. Returns whether it respawned.
## The game listens to [signal FcPlayer.stranded] (FcGame.add_player); a bot no game holds stays where it is.
static func unstrand(bot: FcPlayer, mind: Mind, intent: GSBotIntent) -> bool:
	if intent == null or not intent.stranded or bot.stranded.get_connections().is_empty():
		return false
	mind.ride = null
	bot.stranded.emit(bot.player_id)
	if mind.brain != null:
		mind.brain.ride_ended(true)
	return true


## A bot held still (a countdown, the match end, an admin's freeze) pushes and does not move: twice a second its brain
## forgets that, or every held bot reported itself stranded and was respawned under the match-end scoreboard.
# hot-script: one modulo a tick; twice a second it only asks each held bot's brain to reset, which gs-bot does in gs-sim.
static func rest_held(players: Array[FcPlayer], minds: Array[Mind], tick: int, tick_rate: int) -> void:
	if tick % maxi(1, tick_rate >> 1) != 0:
		return
	for i in players.size():
		var controller := players[i].controller
		if minds[i].brain != null and controller != null and GSFpsAdminModifiers.is_frozen(controller):
			minds[i].brain.ride_ended(true)


## Fetches [member Mind.t_intent] from gs-sim when the bot's think left it there (gs-bot 81, [FcBotThinkAll]).
static func tell_intent(mind: Mind) -> void:
	if mind.t_intent == null and mind.brain != null:
		mind.t_intent = mind.brain.call(&"row_intent")  # perf-lint: allow dynamic_call above the gs-bot floor; only a bot script commands


## [member Mind.t_intent] as the bot's command follows it at [param tick].
static func steer_intent(_game: Object, bot: FcPlayer, mind: Mind, tick: int, tick_rate: float) -> void:
	tell_intent(mind)
	var intent: GSBotIntent = mind.t_intent
	if mind.brain != null:
		FcNativePhases.tally(FcNativePhases.BOTS, true)
	if unstrand(bot, mind, intent) and bot.controller != null:
		# The respawn turned the body to the spawn's view; the brain's aim was for the old place. Commanding that aim would snap the view the whole gap in one tick (headless_bots.medium, 8586 deg/s), so the tick holds the view the spawn gave.
		intent.yaw = bot.controller.state.yaw
		intent.pitch = bot.controller.state.pitch
	var world: World = mind.t_world
	var surf := world.surf_at(tick)
	if surf != null and mind.legs_at == tick:
		return  # Steered in gs-sim's push, which then handed the row back.
	if surf != null:
		surf.steer(bot, mind, intent, tick, tick_rate)
	elif mind.ride != null:
		mind.ride = null

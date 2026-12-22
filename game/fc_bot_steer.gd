extends "fc_bot_guns.gd"

## What the game changes in a brain's intent before it becomes a command: a stranded bot goes back to a spawn, and a surf ride
## steers itself. Both ask the engine or the game, so they stay in script when gs-sim presses the buttons (FcBotCommands).

const FcNativePhases := preload("fc_native_phases.gd")


## gs-bot 0.1.32: a bot stuck on an island with no way off (a surf map with no ride cache) goes back to a spawn. The brain reports again every bot_stranded_sec if that did not free it. Returns whether it respawned.
static func unstrand(game: Object, bot: FcPlayer, mind: Mind, intent: GSBotIntent) -> bool:
	if intent == null or not intent.stranded or game == null or not game.has_method(&"respawn_player"):  # perf-lint: allow dynamic_call only a stranded bot gets past intent.stranded
		return false
	mind.ride = null
	game.call(&"respawn_player", bot.player_id)  # perf-lint: allow dynamic_call once per stranded bot
	if mind.brain != null:
		mind.brain.ride_ended(true)
	return true


## [member Mind.t_intent] as the bot's command follows it at [param tick].
static func steer_intent(game: Object, bot: FcPlayer, mind: Mind, tick: int, tick_rate: float) -> void:
	var intent: GSBotIntent = mind.t_intent
	if mind.brain != null:
		FcNativePhases.tally(FcNativePhases.BOTS, mind.brain.aim.is_native())
	if unstrand(game, bot, mind, intent) and bot.controller != null:
		# The respawn turned the body to the spawn's view; the brain's aim was for the old place. Commanding that aim would snap the view the whole gap in one tick (headless_bots.medium, 8586 deg/s), so the tick holds the view the spawn gave.
		intent.yaw = bot.controller.state.yaw
		intent.pitch = bot.controller.state.pitch
	var world: World = mind.t_world
	var surf := world.surf_at(tick)
	if surf != null:
		surf.steer(bot, mind, intent, tick, tick_rate)
	elif mind.ride != null:
		mind.ride = null

extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcBotCommands := preload("../game/fc_bot_commands.gd")
const FcBotLoadouts := preload("../game/fc_bot_loadouts.gd")
const FcGame := preload("../game/fc_game.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcRosterBots := preload("../game/fc_roster_bots.gd")
const FcMap := preload("../maps/fc_map.gd")

## A bot holds ATTACK for as long as it wants to shoot. A semi-automatic gun fires on a fresh press only, so the
## bot lets its trigger go between shots as it writes its command; a person's held trigger still fires once. [codeblock]
## ./game.sh test headless_bot_trigger [/codeblock]

const TICK_RATE := 64
const HUMAN := 7
const DRAW_TICKS := 128
const HELD_TICKS := 256
const SECTIONS := 1
const CHECKS := 6

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact headless bot trigger")
	_held_trigger()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _held_trigger() -> void:
	_section("a bot holding its trigger keeps firing a semi-automatic gun")
	FcBotLoadouts.mode = "shotgun"
	var game := FcGame.new()
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	_check(game.setup(FcMap.by_id(&"dm_atrium")).ok, "the game sets up")
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	var bot_id := FcGame.BOT_SESSION_BASE + 1
	var _b := game.add_player(bot_id, "Bot")
	var _h := game.add_player(HUMAN, "Human")
	game.start(0)
	for i in DRAW_TICKS:
		game.tick({})
	var bot := game.player_for(bot_id)
	var human := game.player_for(HUMAN)
	# The person gets the bot's kit, so both hold the same gun.
	var _given := game._give_bot_loadout(human)
	for i in DRAW_TICKS:
		game.tick({})

	# The bot's command as its think writes it, for a brain that wants to shoot on every think.
	var mind := FcBots.Mind.new()
	var intent := GSBotIntent.new()
	intent.fire = true
	var bot_move := GSFpsCommand.new()
	var bot_fire := GSWeaponCommand.new()
	var human_fire := GSWeaponCommand.new()
	human_fire.set_button(GSWeaponCommand.BUTTON_ATTACK, true)
	var bot_before := bot.arsenal.current().magazine
	var human_before := human.arsenal.current().magazine
	for i in HELD_TICKS:
		FcBots._write(intent, bot_move, bot_fire, mind, bot)
		game.tick({bot_id: [bot_move, bot_fire], HUMAN: [GSFpsCommand.new(), human_fire]})

	var bot_shots := bot_before - bot.arsenal.current().magazine
	var human_shots := human_before - human.arsenal.current().magazine
	_check(bot_shots >= 3, "the bot fires again and again", "%d shots with %s" % [bot_shots, bot.arsenal.current().id()])
	_check(human_shots == 1, "a person's held trigger fires once", "%d shots with %s" % [human_shots, human.arsenal.current().id()])
	intent.fire = false
	FcBots._write(intent, bot_move, bot_fire, mind, bot)
	_check(not bot_fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK), "a bot that does not want to shoot holds nothing")
	_check(_pulls(bot, true) * 2 == HELD_TICKS, "gs-sim's bot table gets a trigger let go between shots", "%d pulls" % _pulls(bot, true))
	_check(_pulls(bot, false) * 2 == HELD_TICKS, "and from the script loops too", "%d pulls" % _pulls(bot, false))
	FcBotLoadouts.mode = FcBotLoadouts.ALL
	remove_child(game)
	game.queue_free()
	_done()


## How many of HELD_TICKS thinks that all want to shoot reach the bot table with the trigger down.
func _pulls(bot: FcPlayer, native: bool) -> int:
	var was := FcRosterBots.enabled
	FcRosterBots.enabled = native
	var commands := FcBotCommands.new()
	var minds: Array[FcBots.Mind] = [FcBots.Mind.new()]
	var players: Array[FcPlayer] = [bot]
	var pending: Array[int] = [0]
	var down := 0
	for i in HELD_TICKS:
		commands._ints.resize(FcBotCommands.INTS)
		commands._ints[2] = GSBotIntentTable.FIRE
		down += commands._pressed(players, minds, pending)[2] & GSBotIntentTable.FIRE
	FcRosterBots.enabled = was
	return down


func _section(title: String) -> void:
	_entered += 1
	print("")
	print("-- %s" % title)


func _done() -> void:
	_completed += 1

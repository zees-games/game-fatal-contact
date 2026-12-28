extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcBotLoadouts := preload("../game/fc_bot_loadouts.gd")
const FcRosterBots := preload("../game/fc_roster_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcMap := preload("../maps/fc_map.gd")

## A bot holds ATTACK for as long as it wants to shoot. A semi-automatic gun fires on a fresh press only, so the
## bot lets its trigger go between shots as it writes its command; a person's held trigger still fires once. [codeblock]
## ./game.sh test headless_bot_trigger [/codeblock]

const TICK_RATE := 64
const HUMAN := 7
const DRAW_TICKS := 128
const HELD_TICKS := 256
const SECTIONS := 1
const CHECKS := 4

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

	# The bot's trigger as gs-sim presses it each think (GSSimRosterBots.press), for a brain that always wants to shoot.
	var mind := FcBots.Mind.new()
	var native := FcRosterBots.new().ready()
	var bot_move := GSFpsCommand.new()
	var bot_fire := GSWeaponCommand.new()
	var human_fire := GSWeaponCommand.new()
	human_fire.set_button(GSWeaponCommand.BUTTON_ATTACK, true)
	var bot_before := bot.arsenal.current().magazine
	var human_before := human.arsenal.current().magazine
	for i in HELD_TICKS:
		bot_fire.set_button(GSWeaponCommand.BUTTON_ATTACK, _pressed(native, mind, bot, true))
		game.tick({bot_id: [bot_move, bot_fire], HUMAN: [GSFpsCommand.new(), human_fire]})

	var bot_shots := bot_before - bot.arsenal.current().magazine
	var human_shots := human_before - human.arsenal.current().magazine
	_check(bot_shots >= 3, "the bot fires again and again", "%d shots with %s" % [bot_shots, bot.arsenal.current().id()])
	_check(human_shots == 1, "a person's held trigger fires once", "%d shots with %s" % [human_shots, human.arsenal.current().id()])
	_check(not _pressed(native, mind, bot, false), "a bot that does not want to shoot holds nothing")
	FcBotLoadouts.mode = FcBotLoadouts.ALL
	remove_child(game)
	game.queue_free()
	_done()


## Whether gs-sim holds [param bot]'s trigger down this think, its brain wanting to shoot or not ([param want]).
func _pressed(native: Object, mind: FcBots.Mind, bot: FcPlayer, want: bool) -> bool:
	var row := PackedInt64Array([0, 0, int(want), 0, 0, 0])
	var minds: Array[FcBots.Mind] = [mind]
	var bots: Array[FcPlayer] = [bot]
	var pending: Array[int] = [0]
	var got: PackedInt64Array = native.press(row, minds, bots, pending)
	return got[2] & 1 != 0


func _section(title: String) -> void:
	_entered += 1
	print("")
	print("-- %s" % title)


func _done() -> void:
	_completed += 1

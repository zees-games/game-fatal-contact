extends RefCounted
## The gun a kit bot draws on the tick its throw ends, from script and from gs-sim's act, for headless_botthreads.

const FcBots := preload("../game/fc_bots.gd")
const FcBotCommands := preload("../game/fc_bot_commands.gd")
const FcPlayer := preload("../game/fc_player.gd")


## [slot the script path asks for, slot gs-sim's presses ask for, the primary's slot]: [param bot] has its sidearm back in hand
## after a throw and nobody to shoot, on a tick it checks its guns. Empty without gs-sim's act.
static func slots(game: Object, bot: FcPlayer, tick_rate: float) -> Array[int]:
	var table: Object = ClassDB.instantiate(GSSim.MODULES.get(&"bot_table", &"")) if GSSim.has(&"bot_table") else null
	var tier: Object = ClassDB.instantiate(&"GSSimThinkTier") if table != null and table.has_method(&"act") else null
	if tier == null:
		return []
	bot.set_meta(&"bot_loadout", &"test")
	var _drawn := bot.arsenal.equip(AwWeaponIds.SLOT_SIDEARM)
	var players: Array[FcPlayer] = [bot]
	table.call(&"roster", PackedInt32Array([bot.player_id]))
	var tick := FcBots.GUN_CHECK_EVERY * 100
	var scripted := _ending(game, bot, tick, tick_rate)
	var by_script: GSWeaponCommand = FcBots.think_finish(game, bot, scripted, tick, tick_rate)[1]
	var native := _ending(game, bot, tick, tick_rate)
	var minds: Array[FcBots.Mind] = [native]
	var pending: Array[int] = [0]
	var out: Array[Array] = [[]]
	if not FcBotCommands.new().act(table, tier, game, players, minds, pending, tick, tick_rate, out):
		return [by_script.slot, -1, AwWeaponIds.SLOT_PRIMARY]
	return [by_script.slot, (out[0][1] as GSWeaponCommand).slot, AwWeaponIds.SLOT_PRIMARY]


## A mind whose throw ends at [param tick], its brain's answer in: stand still, no target.
static func _ending(game: Object, bot: FcPlayer, tick: int, tick_rate: float) -> FcBots.Mind:
	var world := FcBots.world_for(game)
	world.refresh(tick, tick_rate)
	var mind := FcBots.Mind.new()
	mind.brain = GSBotBrain.new(bot.player_id)
	mind.throw_stage = FcBots.THROW_BACK
	mind.throw_back = bot.arsenal.current_slot()
	mind.throw_at = tick - 10
	mind.t_world = world
	mind.t_me = world.contact(bot.player_id)
	mind.t_intent = GSBotIntent.new()
	mind.t_intent.target_id = -1
	return mind

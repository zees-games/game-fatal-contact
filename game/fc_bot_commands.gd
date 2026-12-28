extends RefCounted
## What gs-sim's bot tick keeps between presses of the bots' intents into commands ([code]GSSimFcBotTick[/code] runs
## [code]GSSimBotTable.act[/code]). The table keeps each grenade throw and [FcBots.Mind] holds a copy.

const FcRosterBots := preload("fc_roster_bots.gd")

## Bot thinks closed here since start (the suites read it to know the native path ran).
static var native_thinks := 0
## Thinks the table declined, whose bots press nothing that tick.
static var script_thinks := 0

## Whether the table's throws are the minds'; false hands them over before the next call.
var synced := false
## The loops over the bots in gs-sim.
var roster := FcRosterBots.new()
# The command buttons of each intent bit (fire, crouch, jump, walk, air jump, throw, use, stranded), the attack button and the
# buttons a coast holds (the last two, filled from [FcBots] at the handover).
var _rules := PackedInt64Array([
	0, GSFpsCommand.BUTTON_CROUCH, GSFpsCommand.BUTTON_JUMP, GSFpsCommand.BUTTON_WALK, GSFpsCommand.BUTTON_USER_0, 0, 0, 0,
	GSWeaponCommand.BUTTON_ATTACK, 0, 0, 0, 0, 0, GSWeaponCommand.BUTTON_USE, 0,
	GSWeaponCommand.BUTTON_ATTACK, 0, 0])

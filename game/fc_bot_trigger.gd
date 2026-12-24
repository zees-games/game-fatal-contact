extends RefCounted

## Lets a bot's trigger go on every other think while it holds a semi-automatic, burst or melee weapon. Those fire on
## a fresh press only: held down, the gun fires once and the bot then stands looking at its target.

const FcBotBeat := preload("fc_bot_beat.gd")
const FcPlayer := preload("fc_player.gd")


## What the trigger of this think is, when the bot wants to shoot or not ([param want]).
# hot-script: two tests per bot think on a command the script think is writing
static func press(beat: FcBotBeat, bot: FcPlayer, want: bool) -> bool:
	if beat == null or not want:
		if beat != null:
			beat.trigger_down = false
		return want

	var slot: GSWeaponSlot = bot.arsenal.current() if bot != null and bot.arsenal != null else null
	var mode := slot.fire_mode() if slot != null else GSWeaponDef.Fire.AUTO
	beat.trigger_down = not (beat.trigger_down and (mode == GSWeaponDef.Fire.SEMI or mode == GSWeaponDef.Fire.BURST))
	return beat.trigger_down

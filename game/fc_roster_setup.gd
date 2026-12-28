extends RefCounted
## The loops over the thinking bots before their brains run and over the firing bots' weapons, in gs-sim
## ([code]GSSimRosterSetup[/code], docs/native-server-tick.md). A brain is made by [method FcBots.make_brain], once a bot.

const FcBots := preload("fc_bots.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayer := preload("fc_player.gd")

## Passes taken here since start.
static var taken: int = 0
static var _missing := false
static var _native: Object = null


## The native loops, or null without gs-sim.
static func ready() -> Object:
	if _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_setup"):
			_missing = true
			return null
		_native = ClassDB.instantiate(&"GSSimRosterSetup")
		_native.set_shares(FcBots.RECOIL_CONTROL, GSBotProfile.DEFAULT_PRESET)
	return _native


## Makes row [code]i[/code]'s brain, for GSSimRosterSetup.begin (gs-sim's bot tick asks once a tick).
static func maker(game: Object, world: FcBots.World, players: Array[FcPlayer], minds: Array[FcBots.Mind], tick: int) -> Callable:
	return func(i: int) -> bool: return FcBots.make_brain(game, players[i], minds[i], tick, world)


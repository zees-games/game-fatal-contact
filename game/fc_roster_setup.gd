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


## Takes [param got] apart, the bot table's answer, and turns the thinking bots back by their recoil: `coasting()`, `firing()`,
## `thinking()` and `standing()` of the native object then stand. Null without gs-sim.
static func begin(got: PackedFloat64Array, game: Object, world: FcBots.World, players: Array[FcPlayer], minds: Array[FcBots.Mind], tick: int,
		tick_rate: float) -> Object:
	var native := ready()
	if native == null:
		return null
	if got.size() > 2 + int(got[0]) + int(got[1]):
		var t_refresh := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		world.refresh(tick, tick_rate)
		if t_refresh != 0: FcFrameProbe.add(&"bot_refresh", t_refresh)
		var _pool: Variant = world.personas_for(FcBots.personas_mode)
	var make := func(i: int) -> bool: return FcBots.make_brain(game, players[i], minds[i], tick, world)
	if not native.begin(got, minds, players, world.persona_epoch, make):
		return null
	taken += 1
	return native


## The recoil numbers of the bots at [param rows] ([constant FcBots.RECOIL_CONTROL] the share kept); the native object's `firing()` then lists
## the rows that had any.
static func recoil(native: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind], rows: PackedInt32Array) -> PackedFloat64Array:
	return native.recoil(minds, players, rows, FcBots.recoil_control)

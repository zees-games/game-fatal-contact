extends RefCounted
## The loops over the thinking bots before their brains run and over the firing bots' weapons, in gs-sim
## ([code]GSSimRosterSetup[/code], cvar bot_native_roster, docs/native-server-tick.md). [FcBotCoast] and [FcBotCommands] keep
## their script loops for what it declines: a bot whose brain is still to be made, or one without a contact row.

const FcBots := preload("fc_bots.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayer := preload("fc_player.gd")
const FcRosterBots := preload("fc_roster_bots.gd")

## Passes taken here since start, and those handed back to script.
static var taken: int = 0
static var refused: int = 0
static var _missing := false
static var _native: Object = null


## The native loops, or null when they are off or gs-sim lacks them.
static func ready() -> Object:
	if not FcRosterBots.enabled or _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_setup"):
			_missing = true
			FcNativePhases.warn_lacks("bot_native_roster", "GSSimRosterSetup")
			return null
		_native = ClassDB.instantiate(&"GSSimRosterSetup")
		_native.set_shares(FcBots.RECOIL_CONTROL, GSBotProfile.DEFAULT_PRESET)
	return _native


## Takes [param got] apart, the bot table's answer, and turns the thinking bots back by their recoil: `coasting()`, `firing()`
## and `thinking()` of the native object then stand. Null when script must: a brain is to be made, in row order.
static func begin(got: PackedFloat64Array, world: FcBots.World, players: Array[FcPlayer], minds: Array[FcBots.Mind], tick: int,
		tick_rate: float) -> Object:
	var native := ready()
	if native == null:
		return null
	if got.size() > 2 + int(got[0]) + int(got[1]):
		# What the first thinking bot's FcBots.brain_ready does for all of them.
		var t_refresh := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		world.refresh(tick, tick_rate)
		if t_refresh != 0: FcFrameProbe.add(&"bot_refresh", t_refresh)
		var _pool: Variant = world.personas_for(FcBots.personas_mode)
	if native.begin(got, minds, players, world.persona_epoch):
		taken += 1
		return native
	refused += 1
	return null


## The recoil numbers of the bots at [param rows], [method FcBots.recoil_row] each; the native object's `firing()` then lists
## the rows that had any.
static func recoil(native: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind], rows: PackedInt32Array) -> PackedFloat64Array:
	return native.recoil(minds, players, rows, FcBots.recoil_control)

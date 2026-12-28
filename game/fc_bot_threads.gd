extends RefCounted

## A tick of bot commands in three steps (see [method FcBotCoast.begin_all]): the snapshot and bookkeeping of every bot; the
## brains' decisions, one gs-sim call whose scans run on [member threads] Rust threads (cvar `bot_threads`); the commands from
## the intents. The motor and weapons run after, from those commands. A brain gs-sim leaves out (a game's own overriding
## one) thinks after the call, on the main thread.

const FcBots := preload("fc_bots.gd")
const FcPlayer := preload("fc_player.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcBotCoast := preload("fc_bot_coast.gd")
const FcBotCommands := preload("fc_bot_commands.gd")
const FcBotState := preload("fc_bot_state.gd")
const FcBotThinkAll := preload("fc_bot_think_all.gd")
const FcRosterSetup := preload("fc_roster_setup.gd")
const FcSideLoops := preload("fc_side_loops.gd")
const FcWalkTold := preload("fc_walk_told.gd")

static var _native: Object = null

## Rust threads the brains' scans run on (the main thread is one); 0 and 1 stay on the main thread.
static var threads: int = launch_default()

## [member threads] on a threaded web engine (gs-server-deploy's `index-mt`, picked when the page is
## cross-origin isolated): the browser's main thread draws too, so the brains go to workers there.
const WEB_THREADS := 4


## Most brain threads [method native_default] gives; the cvar sets any count. On staging02 at 64 players 3 threads took the sim from 24.7 to 22.3 ms/tick and 6 gave nothing more.
const NATIVE_THREADS_MAX := 4


## [member threads] before the cvar says otherwise: [constant WEB_THREADS] (at most the browser's cores) on a threaded web engine, [method native_default] on a desktop or dedicated server, 0 on the
## single-threaded web engine, which always thinks on the main thread. The page's `?bot_threads=N` overrides the web count, so a browser measurement can compare counts from a URL.
static func launch_default() -> int:
	if not GSPlatform.is_web():
		return native_default() if GSPlatform.has_threads() else 0
	if not GSPlatform.has_threads():
		return 0
	var asked := FcFrameProbe.launch_value("bot_threads")
	if asked.is_valid_int():
		return clampi(int(asked), 0, 64)
	return mini(WEB_THREADS, OS.get_processor_count())


## A quarter of the machine's threads, at most [constant NATIVE_THREADS_MAX]; 0 (one bot after another)
## below 8, where the game's own threads already fill the cores.
static func native_default() -> int:
	var n := mini(floori(OS.get_processor_count() / 4.0), NATIVE_THREADS_MAX)
	return n if n >= 2 else 0

## srv_bots outside the brains, by part, for the sim host's SIM_HOST_PHASES line (`--sim_sections` 1 or 2): the
## begin and finish steps and the phase merge; sb_gather and sb_apply are the net bridge's loops either side of
## [method think_all]. A clock read a part.
const PHASES := ["sb_gather", "sb_begin", "sb_merge", "sb_finish", "sb_apply"]
enum { SB_GATHER, SB_BEGIN, SB_MERGE, SB_FINISH, SB_APPLY }
static var phase_timers: bool = false
static var phase_us := PackedInt64Array([0, 0, 0, 0, 0])


## Charges the time since [param since] to part [param part] and returns the clock for the next one; 0 and no clock
## read while [member phase_timers] is off.
static func phase(part: int, since: int) -> int:
	if not phase_timers:
		return 0
	var now := Time.get_ticks_usec()
	phase_us[part] += now - since
	return now


## The clock [method phase] counts from; 0 while [member phase_timers] is off.
static func phase_start() -> int:
	return Time.get_ticks_usec() if phase_timers else 0


## Whether [param bot_count] bots go through [method think_all] this tick: gs-sim thinks for all of them in one call at
## any count and with no brain threads.
static func takes(bot_count: int) -> bool:
	return bot_count > 0 and FcBotThinkAll.ready()


## [move, fire] per bot, in order, as [method FcBots.think] gives each one. [param players] and
## [param minds] are parallel arrays.
static func think_all(game: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind], tick: int, tick_rate: float) -> Array[Array]:
	var out: Array[Array] = []
	out.resize(players.size())
	_tick_native().think_all(game, players, minds, tick, tick_rate, out)
	return out


## gs-sim's bot tick (GSSimFcBotTick), told once the scripts it asks.
static func _tick_native() -> Object:
	if _native == null:
		_native = FcSideLoops.make_native(&"GSSimFcBotTick", &"think_all")
		_native.setup({"bots": FcBots, "mind": FcBots.Mind, "threads": load((FcBots as Script).resource_path.get_base_dir().path_join("fc_bot_threads.gd")), "coast": FcBotCoast,
			"state": FcBotState, "roster_setup": FcRosterSetup, "think_all": FcBotThinkAll, "think_lib": GSBotThinkAll,
			"brain": GSBotBrain, "probe": FcFrameProbe, "walk_told": FcWalkTold, "log": GSLog,
			"attack": GSWeaponCommand.BUTTON_ATTACK, "teleport_jump": FcBots.TELEPORT_JUMP, "commands": FcBotCommands,
			"cost": GSFrameCost, "phases": FcNativePhases,
			"sprint": GSFpsCommand.BUTTON_SPRINT, "gun_beat": FcBots.GUN_CHECK_EVERY, "cook_sec": FcBots.COOK_SEC,
			"give_up_sec": FcBots.THROW_GIVE_UP_SEC, "phase_bots": FcNativePhases.BOTS, "us_think": FcNativePhases.US_THINK,
			"move_command": GSFpsCommand, "fire_command": GSWeaponCommand,
			"coast_moves": FcBots._COAST_MOVE, "coast_fires": FcBots._COAST_FIRE,
			"world": FcBots.World, "settings": GSBotSettings, "contacts": FcBots.FcBotContacts, "player": FcPlayer,
			"objective": GSBotObjective, "points": FcBots.FcControlPoints, "contact": GSBotContact,
			"contact_table": GSBotContactTable, "weapon_def": GSWeaponDef, "chest": FcBots.CHEST,
			"stagger_above": FcBots.AUTO_STAGGER_ABOVE, "personas_off": FcBots.PERSONAS_OFF})
		FcBots.Mind.taker = _native
		FcBots.World.ticker = _native
	return _native


extends RefCounted

## `bot_native_think_all`: gs-bot's GSBotThinkAll (gs-bot 78) decides for every bot of the tick in one gs-sim call, on the
## main thread with the scans on [member FcBotThreads.threads] Rust threads. A bot it leaves out (just respawned, a goal
## to plan, a brain with a think of its own) thinks as before. The same intents; off, or without either addon, every bot does.
## With gs-bot 81 a think script has no part in leaves its intent in gs-sim, where the bot's command row reads it.

const FcBots := preload("fc_bots.gd")

## The cvar's value.
static var on: bool = true
static var _has: bool = GSAddonApi.build_level("gs_bot") >= 78
static var _has_rows: bool = GSAddonApi.build_level("gs_bot") >= 81
## GSBotThinkAll.LEFT: the bot is the caller's to think for.
const LEFT := 0
## GSBotThinkAll, found beside the brain: a gs-bot at this pack's floor has no such name to parse.
static var _all: GDScript = null
static var _intents: Array[GSBotIntent] = []


## Whether [method run] has the native call: then a match batches at any bot count, with or without brain threads.
static func ready() -> bool:
	if not on or not _has:
		return false
	if _all == null:
		_all = load((GSBotBrain as GDScript).resource_path.get_base_dir().path_join("gs_bot_think_all.gd")) as GDScript
		if _all == null:
			_has = false
			return false
	return _all.call(&"available")  # perf-lint: allow dynamic_call once a tick; gs-bot 78 is above the floor


## Thinks for every one of [param jobs] the call can (their t_intent is set) and returns the rest. With [param resident] the
## caller takes a null t_intent for one gs-sim holds ([method FcBots.tell_intent] fetches it).
static func run(jobs: Array[FcBots.Mind], threads: int, resident := false) -> Array[FcBots.Mind]:
	if jobs.is_empty() or not ready():
		return jobs
	var brains: Array[GSBotBrain] = []  # perf-lint: allow alloc once a tick, not per bot
	var mes: Array[GSBotContact] = []  # perf-lint: allow alloc once a tick, not per bot
	for mind: FcBots.Mind in jobs:
		brains.append(mind.brain)
		mes.append(mind.t_me)
	var world: FcBots.World = jobs[0].t_world
	if resident and _has_rows and _all.call(&"rows_available"):  # perf-lint: allow dynamic_call once a tick; gs-bot 81 is above the floor
		return _run_rows(jobs, brains, mes, world, threads)
	var intents: Array[GSBotIntent] = _all.call(&"run", brains, mes, world, world.now(), maxi(threads, 1))  # perf-lint: allow dynamic_call once a tick; gs-bot 78 is above the floor
	var rest: Array[FcBots.Mind] = []  # perf-lint: allow alloc once a tick, not per bot
	for i in jobs.size():
		if intents[i] == null:
			rest.append(jobs[i])
		else:
			jobs[i].t_intent = intents[i]
	return rest


static func _run_rows(jobs: Array[FcBots.Mind], brains: Array[GSBotBrain], mes: Array[GSBotContact], world: FcBots.World,
		threads: int) -> Array[FcBots.Mind]:
	var words: PackedByteArray = _all.call(&"run_rows", brains, mes, world, world.now(), maxi(threads, 1), _intents)  # perf-lint: allow dynamic_call once a tick; gs-bot 81 is above the floor
	var rest: Array[FcBots.Mind] = []  # perf-lint: allow alloc once a tick, not per bot
	for i in jobs.size():
		if words[i] == LEFT:
			rest.append(jobs[i])
		else:
			jobs[i].t_intent = _intents[i]
	_intents.clear()
	return rest

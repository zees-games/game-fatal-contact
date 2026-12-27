extends RefCounted

## gs-bot's GSBotThinkAll decides for every bot of the tick in one gs-sim call, on the main thread, the scans on
## [member FcBotThreads.threads] Rust threads; a bot it leaves out (a game's own overriding brain) thinks by itself. A think
## script has no part in leaves its intent in gs-sim for the bot's command row.

const FcBots := preload("fc_bots.gd")

static var _intents: Array[GSBotIntent] = []


## Whether gs-sim is loaded: then a match batches at any bot count, with or without brain threads.
static func ready() -> bool:
	return GSBotThinkAll.available()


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
	if resident:
		return _run_rows(jobs, brains, mes, world, threads)
	var intents: Array[GSBotIntent] = GSBotThinkAll.run(brains, mes, world, world.now(), maxi(threads, 1))
	var rest: Array[FcBots.Mind] = []  # perf-lint: allow alloc once a tick, not per bot
	for i in jobs.size():
		if intents[i] == null:
			rest.append(jobs[i])
		else:
			jobs[i].t_intent = intents[i]
	return rest


static func _run_rows(jobs: Array[FcBots.Mind], brains: Array[GSBotBrain], mes: Array[GSBotContact], world: FcBots.World,
		threads: int) -> Array[FcBots.Mind]:
	var words := GSBotThinkAll.run_rows(brains, mes, world, world.now(), maxi(threads, 1), _intents)
	var rest: Array[FcBots.Mind] = []  # perf-lint: allow alloc once a tick, not per bot
	for i in jobs.size():
		if words[i] == GSBotThinkAll.LEFT:
			rest.append(jobs[i])
		else:
			jobs[i].t_intent = _intents[i]
	_intents.clear()
	return rest

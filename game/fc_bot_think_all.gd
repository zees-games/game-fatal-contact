extends RefCounted

## gs-bot's GSBotThinkAll decides for every bot of the tick in one gs-sim call, on the main thread, the scans on
## [member FcBotThreads.threads] Rust threads; a bot it leaves out (a game's own overriding brain) thinks by itself. A think
## script has no part in leaves its intent in gs-sim for the bot's command row. gs-sim also gathers the brains and hands
## the intents back (GSSimRosterBots.thinkers, thought).

const FcBots := preload("fc_bots.gd")

static var _native: Object = null
static var _intents: Array[GSBotIntent] = []
static var _brains: Array[GSBotBrain] = []
static var _mes: Array[GSBotContact] = []


## Whether gs-sim is loaded: then a match batches at any bot count, with or without brain threads.
static func ready() -> bool:
	return GSBotThinkAll.available()


## Thinks for every one of the [param pending] rows of [param minds] the call can (their t_intent is set, null for one
## gs-sim holds: [method FcBots.tell_intent] fetches it) and returns the rows left out.
static func run(pending: Array[int], minds: Array[FcBots.Mind], threads: int) -> PackedInt32Array:
	if not ready():
		return PackedInt32Array(pending)
	if _native == null:
		_native = ClassDB.instantiate(&"GSSimRosterBots")
	_native.thinkers(pending, minds, _brains, _mes)
	var world: FcBots.World = minds[pending[0]].t_world
	var words := GSBotThinkAll.run_rows(_brains, _mes, world, world.now(), maxi(threads, 1), _intents)
	var left: PackedInt32Array = _native.thought(pending, minds, words, _intents)
	_intents.clear()
	_brains.clear()
	_mes.clear()
	return left

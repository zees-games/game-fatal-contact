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


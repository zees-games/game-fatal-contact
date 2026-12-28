extends RefCounted

## Team mates pass through each other (mp_teamblock 0), so bots on one route walked inside one another. Once the thinks
## are made, a grounded bot with a team mate bot closer than [member radius] is turned away: in gs-sim (GSSimBotSpacing),
## which asks a mod's own [member spacing], a subclass of gs-bot's GSBotSpacing with hooks of its own, for the pushes.
## Only the driven bots are read: a bot is never steered away from a human, which read as being pushed off them.

const FcPlayer := preload("fc_player.gd")
const FcPlayerNet := preload("fc_player_net.gd")
const PATH := "res://addons/gs_bot/runtime/gs_bot_spacing.gd"
## GSBotSpacing's methods the native pass answers itself.
const HOOKS: PackedStringArray = ["pushes", "nudge", "_tie"]

## The cvar `bot_spacing`: metres centre to centre, 0 = off.
static var radius := 0.9
## The spacing in use: gs-bot's own on first need, or the one a mod put here.
static var spacing: RefCounted = null
## Passes worked in gs-sim since start.
static var native_passes: int = 0
static var _stock: GDScript = null
static var _looked := false
static var _native: Object = null
static var _missing := false
## Each bot's nudged command, its own: the brain keeps the one it made and may repeat it, so it is never written.
static var _turned: Dictionary[int, GSFpsCommand] = {}


## GSSimBotSpacing, told of a spacing with hooks of its own; null without gs-sim.
static func _ready_native() -> Object:
	if not _looked:
		_looked = true
		if ResourceLoader.exists(PATH):
			_stock = load(PATH)
			if spacing == null:
				spacing = _stock.new()
	if _missing or spacing == null:
		return null
	if _native == null:
		if not GSSim.has(&"bot_spacing"):
			_missing = true
			return null
		_native = ClassDB.instantiate(&"GSSimBotSpacing")
		_native.call(&"stock_state", GSFpsState)  # perf-lint: allow dynamic_call once, when gs-sim's class is made
	_native.asked = spacing if GSNativeHooks.overridden(spacing, _stock, HOOKS, "bot_spacing") else null
	return _native


## Writes what the thinks made ([param made_all]: a [code][move, fire][/code] per bot) to [param nets], turned as [method driven]
## turns them, in one gs-sim call. False with nothing written when there are no pairs to turn.
# native-twin: GSSimBotSpacing.drive_made
static func made(game: Object, bots: Array[FcPlayer], nets: Array[FcPlayerNet], made_all: Array) -> bool:  # perf-lint: allow untyped_array the thinks' own [move, fire] pairs
	if made_all.is_empty():
		return false
	var native := _ready_native()
	if native == null:
		return false
	if native.drive_made(game, bots, bots, nets, made_all, _turned, radius, spacing.weight) < 0:
		return false
	native_passes += 1
	return true


## [method turn] over the server's driven bots: [param nets] hold each one's last_move, in [param bots]' order.
## A bot's command is decided on the server's present, so its view lag and bracket are cleared here too.
# native-twin: GSSimBotSpacing.drive
static func driven(game: Object, bots: Array[FcPlayer], nets: Array[FcPlayerNet]) -> void:
	var native := _ready_native()
	if native != null and native.drive(game, bots, bots, nets, _turned, radius, spacing.weight) >= 0:
		native_passes += 1


## [param moves] (one per bot of [param bots]) with the crowded ones replaced by a turned copy.
# native-twin: GSSimBotSpacing.turn
static func turn(game: Object, bots: Array[FcPlayer], moves: Array[GSFpsCommand]) -> void:
	if radius <= 0.0 or bots.is_empty():
		return
	var native := _ready_native()
	if native != null and native.turn(game, bots, bots, moves, _turned, radius, spacing.weight) >= 0:
		native_passes += 1

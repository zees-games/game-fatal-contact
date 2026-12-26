extends RefCounted

## Team mates pass through each other (mp_teamblock 0), so bots on one route walked inside one another. Once the thinks
## are made, a grounded bot with a team mate bot closer than [member radius] is turned away: in gs-sim (GSSimBotSpacing), else
## by the script here around gs-bot's GSBotSpacing, which also runs for a subclass of that with hooks of its own.
## Only the driven bots are read: a bot is never steered away from a human, which read as being pushed off them.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayer := preload("fc_player.gd")
const FcPlayerNet := preload("fc_player_net.gd")
const FcRosterBots := preload("fc_roster_bots.gd")
const PATH := "res://addons/gs_bot/runtime/gs_bot_spacing.gd"
## GSBotSpacing's methods the native pass answers itself.
const HOOKS: PackedStringArray = ["pushes", "nudge", "_tie", "_script_push"]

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
## Whether this gs-sim writes the made pairs too (GSSimBotSpacing.drive_made).
static var _makes := false
## Each bot's nudged command, its own: the brain keeps the one it made and may repeat it, so it is never written.
static var _turned: Dictionary[int, GSFpsCommand] = {}
## The script passes' working rows: the commands being turned, and each living player's row by id.
static var _moves: Array[GSFpsCommand] = []
static var _row_of: Dictionary[int, int] = {}


## GSSimBotSpacing, or null for the script: switched off, not in this gs-sim, or a spacing with hooks of its own.
# hot-script: a few flag tests a tick that choose native or script, no loop
static func _ready_native() -> Object:
	if not _looked:
		_looked = true
		if ResourceLoader.exists(PATH):
			_stock = load(PATH)
			if spacing == null:
				spacing = _stock.new()
	if not FcRosterBots.enabled or _missing or spacing == null or not spacing.native:
		return null
	if GSNativeHooks.overridden(spacing, _stock, HOOKS, "bot_spacing"):
		return null
	if _native == null:
		if not GSSim.has(&"bot_spacing"):
			_missing = true
			FcNativePhases.warn_lacks("bot_native_roster", "GSSimBotSpacing")
			return null
		_native = ClassDB.instantiate(&"GSSimBotSpacing")
		_makes = _native.has_method(&"drive_made")  # perf-lint: allow dynamic_call once, when gs-sim's class is made
		if _native.has_method(&"stock_state"):  # perf-lint: allow dynamic_call once, as above
			_native.call(&"stock_state", GSFpsState)  # perf-lint: allow dynamic_call once, as above
	return _native


## Writes what the thinks made ([param made_all]: a [code][move, fire][/code] per bot) to [param nets], turned as [method driven]
## turns them, in one gs-sim call. False with nothing written: no pairs, or a gs-sim without it; the caller then does both steps.
# native-twin: GSSimBotSpacing.drive_made
static func made(game: Object, bots: Array[FcPlayer], nets: Array[FcPlayerNet], made_all: Array) -> bool:  # perf-lint: allow untyped_array the thinks' own [move, fire] pairs
	if made_all.is_empty():
		return false
	var native := _ready_native()
	if native == null or not _makes:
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
		return
	_moves.clear()
	for net in nets:
		_moves.append(net.last_move)
		net.last_view_lag = -1.0
		net.last_view_back = -1
		net.last_view_tick = -1
		net.last_view_base = -1
	turn(game, bots, _moves)
	for i in nets.size():
		nets[i].last_move = _moves[i]


## [param moves] (one per bot of [param bots]) with the crowded ones replaced by a turned copy.
# native-twin: GSSimBotSpacing.turn
static func turn(game: Object, bots: Array[FcPlayer], moves: Array[GSFpsCommand]) -> void:
	if radius <= 0.0 or bots.is_empty():
		return
	var native := _ready_native()
	if native != null and native.turn(game, bots, bots, moves, _turned, radius, spacing.weight) >= 0:
		native_passes += 1
		return
	if spacing == null:
		return
	var ids := PackedInt64Array()
	var at := PackedVector3Array()
	var groups := PackedInt32Array()
	_row_of.clear()
	for player: FcPlayer in bots:
		if player.controller == null or player.controller.state == null or not player.health.alive:
			continue
		var team: int = game.team_of(player.player_id)
		_row_of[player.player_id] = ids.size()
		ids.append(player.player_id)
		at.append(player.controller.state.position)
		groups.append(team if team > 0 else -1)
	spacing.radius = radius
	var pushes: PackedVector3Array = spacing.pushes(ids, at, groups)
	for i in bots.size():
		var bot := bots[i]
		var row: int = _row_of.get(bot.player_id, -1)
		var move := moves[i]
		if row < 0 or move == null or pushes[row] == Vector3.ZERO or not bot.controller.state.is_grounded():
			continue
		var mine: GSFpsCommand = _turned.get(bot.player_id)
		if mine == null:
			mine = move.duplicate_command()
			_turned[bot.player_id] = mine
		mine.yaw = move.yaw
		mine.pitch = move.pitch
		mine.buttons = move.buttons
		mine.move = spacing.nudge(move.move, move.yaw, pushes[row])
		moves[i] = mine

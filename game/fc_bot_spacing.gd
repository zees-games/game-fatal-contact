extends RefCounted

## Team mates pass through each other (mp_teamblock 0), and bots on one route walked inside one another: heads in
## the camera. Once the thinks are made, a bot on the ground with a team mate closer than [member radius] is turned
## away from it, by gs-bot's GSBotSpacing (gs-sim's crowd grid, or its script). A gs-bot without it changes nothing.

const FcPlayer := preload("fc_player.gd")
const PATH := "res://addons/gs_bot/runtime/gs_bot_spacing.gd"

## The cvar `bot_spacing`: metres centre to centre, 0 = off.
static var radius := 0.9
static var _spacing: RefCounted = null
static var _looked := false
## Each bot's nudged command, its own: the brain keeps the one it made and may repeat it, so it is never written.
static var _turned: Dictionary = {}


## [method turn] over the server's driven bots: [param behaviours] hold each one's last_move, in [param bots]' order.
## A bot's command is decided on the server's present, so its view lag and bracket are cleared here too.
static func driven(game: Object, bots: Array, behaviours: Array) -> void:
	var moves: Array = []
	for behaviour: Object in behaviours:
		moves.append(behaviour.get(&"last_move"))
		behaviour.set(&"last_view_lag", -1.0)
		behaviour.set(&"last_view_back", -1)
		behaviour.set(&"last_view_tick", -1)
		behaviour.set(&"last_view_base", -1)
	turn(game, bots, moves)
	for i in behaviours.size():
		behaviours[i].set(&"last_move", moves[i])


## [param moves] (one per bot of [param bots]) with the crowded ones replaced by a turned copy.
static func turn(game: Object, bots: Array, moves: Array) -> void:
	if radius <= 0.0 or bots.is_empty():
		return
	if not _looked:
		_looked = true
		if ResourceLoader.exists(PATH):
			_spacing = (load(PATH) as GDScript).new()
	if _spacing == null:
		return
	var ids := PackedInt64Array()
	var at := PackedVector3Array()
	var groups := PackedInt32Array()
	var row_of: Dictionary = {}
	for player: FcPlayer in game.players():
		if player.controller == null or player.controller.state == null or not player.health.alive:
			continue
		var team: int = game.team_of(player.player_id)
		row_of[player] = ids.size()
		ids.append(player.player_id)
		at.append(player.controller.state.position)
		groups.append(team if team > 0 else -1)
	_spacing.set(&"radius", radius)
	var pushes: PackedVector3Array = _spacing.call(&"pushes", ids, at, groups)
	for i in bots.size():
		var bot: FcPlayer = bots[i]
		var row: int = row_of.get(bot, -1)
		var move: GSFpsCommand = moves[i]
		if row < 0 or move == null or pushes[row] == Vector3.ZERO or not bot.controller.state.is_grounded():
			continue
		var to: Vector2 = _spacing.call(&"nudge", move.move, move.yaw, pushes[row])
		var mine: GSFpsCommand = _turned.get(bot.player_id)
		if mine == null:
			mine = move.duplicate_command()
			_turned[bot.player_id] = mine
		mine.yaw = move.yaw
		mine.pitch = move.pitch
		mine.buttons = move.buttons
		mine.move = to
		moves[i] = mine

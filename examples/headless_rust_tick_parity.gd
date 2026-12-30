extends GSGameCheckSuite
## The Rust tick (cvar sv_rust_tick: weapon turns, hitscan shots and their damage in gs-sim's GSSimWorld) against the script's:
## a bot match played on and off, every player's movement, vitals, magazine and score each tick, to the bit.

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcRustTick := preload("../game/fc_rust_tick.gd")
const FcWalkTold := preload("../game/fc_walk_told.gd")

const TICK_RATE := 66
const BOTS := 15
const SECONDS := 6.0
## Fast enough to be seen between two hits.
const REGEN := 7.3
const DELAY_SEC := 0.4
const RUST_SECTIONS := 1
const RUST_CHECKS := 6
const FIELDS: Array[String] = ["position.x", "position.y", "position.z", "velocity.x", "velocity.y", "velocity.z", "yaw", "pitch",
	"health", "armour", "alive", "magazine", "kills", "deaths"]

var _entered := 0
var _completed := 0
var _ticks: Array[PackedFloat64Array] = []
## [weapon turns taken, shots traced, hits, kills, shots left in script] of the match being played.
var _took: Array[int] = [0, 0, 0, 0, 0]


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: sv_rust_tick 1 and 0 play the same match to the bit")
	_entered += 1
	var was_rust := FcRustTick.enabled
	var script := await _match(false)
	var again := await _match(false)
	var rust := await _match(true)
	FcRustTick.enabled = was_rust
	_check(script[0].size() == int(SECONDS * TICK_RATE), "the match was played (%d ticks)" % script[0].size())
	_check(_hurt(script[0]), "someone was hurt in it")
	_check(_differs(script[0], again[0]).is_empty(), "the script's match repeats itself", _differs(script[0], again[0]))
	_check(script[1][0] == 0 and script[1][1] == 0, "with it off gs-sim took no weapon turn and traced no shot (%s)" % [script[1]])
	_check(rust[1][0] > 0 and rust[1][1] > 0 and rust[1][2] > 0, "with it on it took turns, shots and hits (%s)" % [rust[1]])
	_check(_differs(script[0], rust[0]).is_empty(), "both play the same match to the bit", _differs(script[0], rust[0]))
	_completed += 1
	_report_sections(_entered, _completed, RUST_SECTIONS, RUST_CHECKS)


## One match with the other native lanes as shipped: [each tick's rows, what gs-sim took].
func _match(rust: bool) -> Array:
	_ticks = []
	_took = [0, 0, 0, 0, 0]
	FcRustTick.enabled = rust
	await _play()
	return [_ticks, _took]


func _watch(game: FcGame, players: Array) -> void:
	var guns := game._rust_tick.guns
	var shots := guns.shots.native
	_took = [guns.turns, shots.shots if shots != null else 0, shots.hits if shots != null else 0, shots.kills if shots != null else 0, guns.shots.scripted]
	var row := PackedFloat64Array()
	for p: FcPlayer in players:
		var s: GSFpsState = p.controller.state
		var gun := p.arsenal.current()
		var score := game.match_node.scoreboard.find(p.score_key)
		row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch,
			p.health.health, p.health.armour, float(p.health.alive), gun.magazine if gun != null else -1,
			score.kills if score != null else 0, score.deaths if score != null else 0])
	_ticks.append(row)


func _hurt(ticks: Array) -> bool:
	for row: PackedFloat64Array in ticks:
		for i in range(8, row.size(), FIELDS.size()):
			if row[i] > 0.0 and row[i] < 100.0:
				return true
	return false


## The first tick, player and field two matches differ in, and by what; empty when they are the same.
func _differs(a: Array, b: Array) -> String:
	for t in mini(a.size(), b.size()):
		if a[t] == b[t]:
			continue
		var said := PackedStringArray()
		for i in a[t].size():
			if a[t][i] != b[t][i] and said.size() < 6:
				said.append("Bot%d %s %s, %s" % [i / FIELDS.size(), FIELDS[i % FIELDS.size()], a[t][i], b[t][i]])
		return "first at tick %d: %s" % [t, "; ".join(said)]
	return "" if a.size() == b.size() else "%d and %d ticks" % [a.size(), b.size()]


## The bots of [param game], a mind each into [param minds].
func _join(game: FcGame, minds: Array) -> Array:
	# The server's own setting and the class's delay: every spawn writes the class's numbers over what a suite puts on a player.
	game.config.player_regen = REGEN
	game.player_stack.classes.catalogue.classes[0].regen_delay_sec = DELAY_SEC
	var players: Array = []
	for i in BOTS:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			minds.append(mind)
	return players


## Plays one match, a row of every player each tick.
func _play() -> void:
	var game := FcGame.new()
	game.name = "Arena_rust_%d" % int(FcRustTick.enabled)
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	var minds: Array = []
	var players := _join(game, minds)
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			commands[players[i].player_id] = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
		# The rules change mid-match: a ceiling under the maximum for the last third.
		if tick_index == int(SECONDS * TICK_RATE * 0.66):
			for p: FcPlayer in players:
				p.health.regen_ceiling = 80.0
		# As the net bridge tells them.
		var table: Object = game._native_tick.state if FcWalkTold.FcPlayerRow.resident and FcWalkTold.available() else null
		var told := PackedInt64Array()
		for id: int in commands:
			var fire: GSWeaponCommand = commands[id][1]
			if fire != null:
				told.append_array(PackedInt64Array([id, fire.buttons, fire.slot]))
		FcWalkTold.to = table
		if table != null:
			table.begin_told()
			FcWalkTold.live = table if table.tell_commands(told) else null
		game.tick(commands)
		FcWalkTold.to = null
		FcWalkTold.live = null
		_watch(game, players)
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame

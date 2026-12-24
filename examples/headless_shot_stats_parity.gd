extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcShotStats := preload("../game/fc_shot_stats.gd")
const FcSideLoops := preload("../game/fc_side_loops.gd")

## The shot counters kept by GSSimShotTally (`shot_stats`) file the same shots as the script does: rows, totals, refusal
## reasons and the on-line miss log. Fails when the library has no such class.

const TICK_RATE := 66
const PLAYERS := 6
const ROUNDS := 20
const SHOTS := 40

const SECTIONS := 1
const CHECKS := 12

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: shot counters, gs-sim against the script")
	await _tally_section()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _tally_section() -> void:
	_entered += 1
	_check(ClassDB.class_exists(&"GSSimShotTally"), "the library has GSSimShotTally")
	var game := FcGame.new()
	game.name = "Arena_tally"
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
	var players: Array[FcPlayer] = []
	for i in PLAYERS:
		var made := game.add_player(100 + i, "P%d" % i)
		if made.ok:
			players.append(made.value)
	game.start(0)
	game.tick({})
	await get_tree().physics_frame

	var was: bool = FcSideLoops.shot_stats
	var script := FcShotStats.new()
	var native := FcShotStats.new()
	script._game = game
	native._game = game
	FcSideLoops.shot_stats = false
	script.reset()
	FcSideLoops.shot_stats = true
	native.reset()
	FcSideLoops.shot_stats = was
	_check(script._tally == null and native._tally != null, "only the switched-on counter holds a library tally")

	var diverged := await _fire_rounds(game, players, script, native)
	var t := script.total()
	_check(t["damaged"] > 0 and t["refused"] > 0 and t["prevented"] > 0, "shots were damaged, refused and prevented", str(t))
	_check(t["miss_aim"] > 0 and t["miss_blocked"] > 0 and t["miss_on_line"] > 0, "all three kinds of miss happened", str(t))
	_check(script.on_line_log.size() == FcShotStats.KEEP, "the on-line log filled and wrapped", str(script.on_line_log.size()))
	_check(diverged < 0, "rows, reasons and the log are the script's after every round", "first differing round %d" % diverged)
	_check(t == native.total(), "the totals are the script's", "%s and %s" % [t, native.total()])
	_check(script.total([players[0].player_id]) == native.total([players[0].player_id]), "one shooter's totals are the script's")
	_pellet_lines(game, players, script, native)
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	_completed += 1


## A miss is judged by where its pellets went, on the body the hit zones are built for.
func _pellet_lines(game: FcGame, players: Array[FcPlayer], script: FcShotStats, native: FcShotStats) -> void:
	for i in players.size():
		players[i].global_position = Vector3(0.0, 0.0, 40.0 + 4.0 * i)
	players[0].global_position = Vector3.ZERO
	players[1].global_position = Vector3(0.0, 0.0, -10.0)
	var origin := FcShotStats.chest()
	var through := Vector3(0.0, 0.0, -10.0)
	var wide := Vector3(0.45, 0.0, -10.0)
	var graze := Vector3(FcShotStats.on_line_radius() + 0.03, 0.0, -10.0)
	var cases: Array[Array] = [
		["aimed at a body, the pellet scattered wide of it: aim", through, [wide], [], "miss_aim"],
		["a pellet just outside the torso: aim", graze, [graze], [], "miss_aim"],
		["aimed wide, one pellet through the torso and nothing hit: on line", wide, [wide, through], [wide * 0.3], "miss_on_line"],
		["the pellet through the torso stopped by the level: blocked", wide, [wide, through], [through * 0.3], "miss_blocked"],
	]
	for case: Array in cases:
		var shot := GSShot.make(&"rifle", players[0].player_id, game.current_tick(), 0)
		shot.origin = origin
		shot.direction = (case[1] as Vector3).normalized()
		for to: Vector3 in case[2]:
			shot.pellets.append(to.normalized())
		for at: Vector3 in case[3]:
			shot.impacts.append(origin + at)
		var filed: Array[String] = []
		for stats: FcShotStats in [script, native]:
			var before := stats.row(shot.attacker).duplicate()
			stats._on_resolved(shot)
			var after := stats.row(shot.attacker)
			for kind: String in ["miss_aim", "miss_blocked", "miss_on_line"]:
				if after[kind] == before[kind] + 1:
					filed.append(kind)
		var expected: Array[String] = [case[4], case[4]]
		_check(filed == expected, case[0], "script and native filed %s" % str(filed))


## The same shots into both counters; returns the first round after which they differ, or -1.
func _fire_rounds(game: FcGame, players: Array[FcPlayer], script: FcShotStats, native: FcShotStats) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5151
	var diverged := -1
	for r in ROUNDS:
		for i in players.size():
			players[i].global_position = Vector3(rng.randf_range(-6.0, 6.0), 0.0, rng.randf_range(-6.0, 6.0))
		for s in SHOTS:
			var from := rng.randi_range(0, players.size() - 1)
			var to := (from + rng.randi_range(1, players.size() - 1)) % players.size()
			var shot := GSShot.make(&"rifle", players[from].player_id, game.current_tick(), s)
			shot.origin = players[from].global_position + FcShotStats.chest()
			var aim := players[to].global_position + FcShotStats.chest() - shot.origin
			# Dead on, a hair off, or well wide.
			var off: float = [0.0, 0.15, 2.5][rng.randi_range(0, 2)]
			shot.direction = (aim + aim.cross(Vector3.UP).normalized() * off).normalized()
			var kind := rng.randi_range(0, 9)
			if kind == 0:
				var reason: String = ["rate limit", "shooter dead"][rng.randi_range(0, 1)]
				script._on_refused(shot, reason)
				native._on_refused(shot, reason)
				continue
			if kind < 5:
				var damage := GSDamage.new()
				if kind == 1:
					damage.refused = true
					damage.refusal = ["spawn protection", "friendly fire"][rng.randi_range(0, 1)]
				elif kind == 2:
					damage.armour_absorbed = 4.0
				else:
					damage.health_lost = 12.0
				shot.damages.append(damage)
			elif kind < 7:
				shot.impacts.append(shot.origin + shot.direction * rng.randf_range(0.4, 3.0))
			script._on_resolved(shot)
			native._on_resolved(shot)
		if diverged < 0 and _state(script, players) != _state(native, players):
			diverged = r
		game.tick({})
		await get_tree().physics_frame

	return diverged


static func _state(stats: FcShotStats, players: Array[FcPlayer]) -> String:
	var out := ""
	for p in players:
		out += _sorted(stats.row(p.player_id))
	out += _sorted(stats.refusals)
	for entry: Dictionary in stats.on_line_log:
		out += _sorted(entry)
	return out


static func _sorted(d: Dictionary) -> String:
	var keys: Array = d.keys()
	keys.sort_custom(func(a: Variant, b: Variant) -> bool: return str(a) < str(b))
	var out := "{"
	for k: Variant in keys:
		out += "%s=%s," % [k, var_to_str(d[k])]
	return out + "}"

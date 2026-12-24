extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcGoalTable := preload("../game/fc_goal_table.gd")
const FcGrenades := preload("../game/fc_grenades.gd")
const FcKnifeNear := preload("../game/fc_knife_near.gd")
const FcAwards := preload("../game/fc_awards.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcObjectiveFeed := preload("../game/fc_objective_feed.gd")
const FcFlagCarry := preload("../game/fc_flag_carry.gd")
const FcGlassTrace := preload("../game/fc_glass_trace.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerZones := preload("../game/fc_player_zones.gd")
const FcPresenceNear := preload("../game/fc_presence_near.gd")
const FcSideLoops := preload("../game/fc_side_loops.gd")
const FcToyNear := preload("../game/fc_toy_near.gd")
const FcWeaponSpawns := preload("../game/fc_weapon_spawns.gd")

## `sv_native_unlag_rows`, `sv_native_stomps`, `sv_native_presence`, `sv_native_knives`, `sv_native_toys`,
## `sv_native_grenades`, `sv_native_zones`, `sv_native_progress`, `sv_native_round_freeze`, `sv_native_spawn_waits` (each at 0 against 1) and `sv_native_objectives` (0 against 1 and 2): a bot match with forced stomps plays
## the same both ways, and every "who is near" answer keeps whoever the script's test would accept. A missing native class fails.

const TICK_RATE := 66
const BOTS := 8
const SECONDS := 8.0
const CLASSES: Array[StringName] = [&"GSSimPlayerState", &"GSSimPlayerZones", &"GSSimFalls", &"GSSimUnlagRing", &"GSSimGoals", &"GSSimDeadlines"]
## Where the placed players stand; the last is far from everything.
const SPOTS: Array[Vector3] = [Vector3(0, 0.1, 0), Vector3(8, 0.1, 0), Vector3(-8, 0.1, 0), Vector3(0, 0.1, 8), Vector3(70, 0.1, 70)]

const SECTIONS := 8
const CHECKS := 50

var _entered := 0
var _completed := 0
var _games := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the server's side loops, native against script")
	var was := _switches()
	_test_classes()
	await _test_match()
	await _test_near()
	_test_progress()
	await _test_freeze()
	_test_spawn_waits()
	await _test_objectives()
	await _test_flag_flight()
	_restore(was)
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _switches() -> Array[bool]:
	return [FcSideLoops.unlag_rows, FcSideLoops.stomps, FcSideLoops.presence, FcSideLoops.knives, FcSideLoops.toys,
		FcSideLoops.grenades, FcSideLoops.player_zones, FcSideLoops.progress_goals,
		FcSideLoops.round_freeze, FcSideLoops.spawn_waits]


func _restore(to: Array[bool]) -> void:
	FcSideLoops.unlag_rows = to[0]
	FcSideLoops.stomps = to[1]
	FcSideLoops.presence = to[2]
	FcSideLoops.knives = to[3]
	FcSideLoops.toys = to[4]
	FcSideLoops.grenades = to[5]
	FcSideLoops.player_zones = to[6]
	FcSideLoops.progress_goals = to[7]
	FcSideLoops.round_freeze = to[8]
	FcSideLoops.spawn_waits = to[9]


func _set_all(on: bool) -> void:
	_restore([on, on, on, on, on, on, on, on, on, on])


func _test_classes() -> void:
	_entered += 1
	for cls in CLASSES:
		_check(ClassDB.class_exists(cls), "gs-sim has %s" % cls)
	_check(FcSideLoops.rows_marked(), "the motor marks its rows (gs_player_controller)")
	_completed += 1


func _arena(count: int) -> FcGame:
	_games += 1
	var game := FcGame.new()
	game.name = "Arena_side_%d" % _games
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
	for i in count:
		var _made := game.add_player(100 + i, "P%d" % i)
	game.start(0)
	game.tick({})
	return game


func _drop(game: FcGame) -> void:
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame


## [digests, rewound feet, rewound crouches, stomps, native falls made, native ring made, rows recorded natively].
func _play(on: bool) -> Array:
	_set_all(on)
	var game := _arena(0)
	game.native_unlag = 1 if on else 0
	game.apply_native_unlag()
	var players: Array[FcPlayer] = []
	var minds: Array = []
	for i in BOTS:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			minds.append(mind)
	var stomps := PackedStringArray()
	game.stomped.connect(func(by: int, victim: int, fall: float, _at: Vector3, _sound: StringName, _effect: StringName) -> void:
		var _added := stomps.append("%d %d>%d %.2f" % [game.current_tick(), by, victim, fall]))
	await get_tree().physics_frame
	var digests := PackedStringArray()
	var feet := PackedVector3Array()
	var crouches := PackedFloat64Array()
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			commands[players[i].player_id] = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
		# Now and then one is put over another's head, falling.
		if tick_index % 33 == 20:
			var k := tick_index / 33
			var top := players[k % players.size()]
			var under := players[(k + 1) % players.size()]
			if top.health.alive and under.health.alive:
				under.health.invulnerable_until_tick = -1
				under.controller.state.velocity = Vector3.ZERO
				top.controller.state.position = under.controller.state.position + Vector3(0.0, 1.9, 0.0)
				top.controller.state.velocity = Vector3(0.0, -12.0, 0.0)
		game.tick(commands)
		var row := PackedFloat64Array()
		for p in players:
			var s: GSFpsState = p.controller.state
			row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z,
				p.health.health, 1.0 if p.health.alive else 0.0])
			var at: Variant = game.unlag_position_at(p.player_id, float(game.current_tick()) - 3.5)
			var _f := feet.append(at if at != null else Vector3.INF)
			var _c := crouches.append(game.unlag_crouch_at(p.player_id, float(game.current_tick()) - 3.5))
		var _d := digests.append(row.to_byte_array().hex_encode().md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var out := [digests, feet, crouches, stomps, game._falls != null, game._unlag_native != null, game._ur_rows]
	await _drop(game)
	return out


func _test_match() -> void:
	_entered += 1
	var script := await _play(false)
	var native := await _play(true)
	_check(script[0].size() == int(SECONDS * TICK_RATE), "the match was played (%d ticks)" % script[0].size())
	_check(native[0] == script[0], "states and health are the script's on every tick", "first differing tick %d" % _first_diff(script[0], native[0]))
	var far := 0
	var crouch_far := 0
	for i in mini(script[1].size(), native[1].size()):
		var a: Vector3 = script[1][i]
		var b: Vector3 = native[1][i]
		if a != b and not a.is_equal_approx(b):
			far += 1
		if absf(script[2][i] - native[2][i]) > 0.0001:
			crouch_far += 1
	_check(script[1].size() == native[1].size() and far == 0, "rewound feet agree", "%d differ" % far)
	_check(script[2].size() == native[2].size() and crouch_far == 0, "rewound crouches agree", "%d differ" % crouch_far)
	_check(not script[3].is_empty(), "somebody was stomped (%d)" % script[3].size())
	_check(native[3] == script[3], "the same stomps on the same ticks", "script %s native %s" % [script[3], native[3]])
	_check(native[4] and native[5] and native[6], "the native run used the fall watch, the ring and its rows", str(native.slice(4)))
	_check(not script[4] and not script[5], "the script run used neither", str(script.slice(4)))
	_completed += 1


func _first_diff(a: PackedStringArray, b: PackedStringArray) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())


## One "who is near" answer: [param near] keeps every player of [param must] and leaves out [param far].
func _superset(what: String, near: Variant, must: Array, far: int) -> void:
	var kept := near != null and not must.is_empty()
	if near != null:
		for id: int in must:
			kept = kept and id in near
	_check(kept, "%s: every player the script would accept is named" % what, "%s of %s" % [near, must])
	_check(near != null and not far in near, "%s: the far player is left out" % what, str(near))


## The ids of the players [param accepts] takes, by their feet.
func _who(players: Array[FcPlayer], accepts: Callable) -> Array:
	var out: Array = []
	for p in players:
		if accepts.call(p.controller.state.position):
			out.append(p.player_id)
	return out


func _test_near() -> void:
	_entered += 1
	_set_all(true)
	var game := _arena(SPOTS.size())
	var players: Array[FcPlayer] = []
	for i in SPOTS.size():
		var p: FcPlayer = game.player_for(100 + i)
		players.append(p)
		p.controller.state.position = SPOTS[i]
		p.controller.state.velocity = Vector3.ZERO
	await get_tree().physics_frame
	game.tick({})
	var table := game.state_table()
	_check(table != null, "the game has gs-sim's table of this tick's players")
	var far: int = players[SPOTS.size() - 1].player_id
	var first: Vector3 = players[0].controller.state.position

	var areas: Array[GSObjectiveArea] = [GSObjectiveArea.sphere(SPOTS[0], 3.0), GSObjectiveArea.box(SPOTS[1], Vector3.ONE * 3.0),
		GSObjectiveArea.cylinder(SPOTS[2], 3.0), GSObjectiveArea.sphere(SPOTS[3], 3.0)]
	var defs: Array[GSObjectiveDef] = [GSObjectiveDef.capture(&"a", areas[0]), GSObjectiveDef.capture(&"b", areas[1]),
		GSObjectiveDef.capture(&"c", areas[2]), GSObjectiveDef.flag(&"f", areas[3], 1)]
	var objectives: GSObjectiveSet = GSObjectiveSet.build(defs).value
	var presence := FcPresenceNear.new()
	var inside := _who(players, func(at: Vector3) -> bool:
		return areas.any(func(area: GSObjectiveArea) -> bool: return area.contains(at)))
	_superset("presence", presence.ids(objectives, table), inside, far)
	FcSideLoops.presence = false
	_check(presence.ids(objectives, table) == null, "presence: off is the script's walk")

	var knives := FcKnifeNear.new(game.state_table)
	var thrown := PackedVector3Array([first + Vector3.UP])
	_superset("knives", knives.ids(thrown, 2.0), _who(players, func(at: Vector3) -> bool: return at.distance_to(first) < 2.0), far)
	FcSideLoops.knives = false
	_check(knives.ids(thrown, 2.0) == null, "knives: off is the script's walk")

	var box := GSPropBodyBox.new()
	add_child(box)
	var toy: GSPropBody = null
	for id in GSPropBodyCatalogue.stock().ids():
		toy = box.add_toy(StringName(id), first + Vector3(1.0, 0.5, 0.0))
		if toy != null and toy.body != null and toy.pushable:
			break
	var toys := FcToyNear.new()
	var at_toy := toy.global_position if toy != null else Vector3.INF
	_superset("toys", toys.ids(box, table), _who(players, func(at: Vector3) -> bool: return at.distance_to(at_toy) < 2.0), far)
	FcSideLoops.toys = false
	_check(toys.ids(box, table) == null, "toys: off is the script's walk")
	remove_child(box)
	box.queue_free()

	var zones := FcPlayerZones.new()
	var around := AABB(first - Vector3.ONE * 2.0, Vector3.ONE * 4.0)
	_superset("zones", zones.near_box(around, table), _who(players, func(at: Vector3) -> bool: return around.has_point(at)), far)
	FcSideLoops.player_zones = false
	_check(zones.near_box(around, table) == null, "zones: off is the script's walk")

	var grenades := FcGrenades.new()
	grenades.game = game
	grenades.zones = GSUtilityZones.new()
	grenades._reach_at = first
	grenades._reach = 4.0
	_superset("grenades", grenades._near_ids(), _who(players, func(at: Vector3) -> bool: return at.distance_to(first) <= 4.0), far)
	FcSideLoops.grenades = false
	_check(Array(grenades._near_ids()).size() == players.size(), "grenades: off names everybody")
	await _drop(game)
	_completed += 1


func _test_progress() -> void:
	_entered += 1
	_set_all(true)
	var catalogue: GSAchievementCatalogue = FcAwards.catalogue()
	var table := FcGoalTable.new()
	var played: Dictionary[int, float] = {}
	var on := table.on(played)
	_check(on, "sv_native_progress 1: the native goal table answers")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var progress := GSAchievementProgress.new()
	var differ := PackedStringArray()
	var found := 0
	if on:
		var _seated := table.nearest(1, catalogue, progress)
		for step in 200:
			var a: GSAchievement = catalogue.achievements[rng.randi_range(0, catalogue.achievements.size() - 1)]
			if not a.requirements.is_empty():
				var rule: GSAchievementRule = a.requirements[0]
				progress.set_value(rule.stat, float(rng.randi_range(0, int(rule.value * 1.2))))
				table.wrote(1, rule.stat)
			if step % 23 == 22:
				var _new := progress.mark_unlocked(a.id, step, 1)
				table.earned(1, a.id)
			var script := FcGoalTable.challenge_for(catalogue, progress)
			var native := table.nearest(1, catalogue, progress)
			found += int(int(script[0]) >= 0)
			if native.x != int(script[0]) or (native.x >= 0 and native.y != int(script[1])):
				var _d := differ.append("step %d script %s native %s" % [step, script, native])
	_check(on and found > 0 and differ.is_empty(), "the nearest goal is the script's after every write (%d)" % found, str(differ.slice(0, 3)))
	# The script's loop beside the clock: add, and file the whole seconds once one is held.
	var held := 0.0
	var apart := 0
	var flushes := 0
	if on:
		table.set_played(1, 0.0)
		for i in 100:
			held += 0.025
			var due := held >= 1.0
			apart += int((1 in table.tick(0.025)) != due)
			if due:
				flushes += 1
				held -= floorf(held)
				table.set_played(1, table.played(1) - floorf(table.played(1)))
	_check(on and apart == 0 and flushes == 2 and is_equal_approx(table.played(1), held), "played seconds fall due when the script's do", "%d apart, %d flushes" % [apart, flushes])
	FcSideLoops.progress_goals = false
	_check(not table.on(played), "sv_native_progress 0: the script walks")
	_completed += 1


## Who is held after a freeze, a death under it, an admin's own freeze and the release, plus whether rows named them.
func _freeze_run(on: bool) -> Array:
	_set_all(on)
	var game := _arena(4)
	game.tick({})
	var table: Object = game.state_table()
	var named := table != null and table.has_method(&"hold_moves")
	var seen := PackedStringArray()
	var _a := GSFpsAdminModifiers.set_frozen((game._players[103] as FcPlayer).controller, true)
	for state: int in [GSMatch.State.MATCH_END, GSMatch.State.MATCH_END, GSMatch.State.LIVE]:
		game.match_node.state = state
		game._sync_round_freeze()
		var row := PackedStringArray()
		for id in 4:
			var p: FcPlayer = game._players[100 + id]
			var _r := row.append("%s%s" % [int(GSFpsAdminModifiers.is_frozen(p.controller)), int(p.arsenal.disabled)])
		var _s := seen.append(" ".join(row))
		(game._players[102] as FcPlayer).health.alive = false
		(game._players[102] as FcPlayer).state_row.push_vitals()
	await _drop(game)
	return [seen, named]


func _test_freeze() -> void:
	_entered += 1
	var script: Array = await _freeze_run(false)
	var native: Array = await _freeze_run(true)
	_check(native[1], "sv_native_round_freeze 1: the player table names the holds (GSSimPlayerState.hold_moves)")
	_check(script[0][0] == "11 11 11 10" and script[0][2] == "00 00 00 10", "the script holds, then lets go all but the admin's", str(script[0]))
	_check(native[0] == script[0], "the same holds with the rows", "script %s native %s" % [script[0], native[0]])
	_completed += 1


## What refills on each step of a fixed walk over three waits, with no match behind the points.
func _spawn_run(on: bool) -> Array:
	_set_all(on)
	var spawns := FcWeaponSpawns.new()
	spawns.refresh()
	spawns._due = FcSideLoops.create(FcSideLoops.spawn_waits, &"GSSimDeadlines")
	var native := spawns._due != null
	var seen := PackedStringArray()
	for i in 3:
		var point := "p%d" % i
		spawns._points[point] = {"respawn_sec": [2.05, 1.05, 2.05][i]}
		spawns._drop_point[i] = point
		spawns._on_removed(i, 0)
	for step in 30:
		spawns._physics_process(0.1)
		var left := PackedStringArray()
		for i in 3:
			var point := "p%d" % i
			var waits: bool = int(spawns._due.call(&"due", 1 << 62).find(spawns._due_keys.get(point, -1))) >= 0 if native else spawns._waiting.has(point)
			if waits:
				var _l := left.append(point)
		var _s := seen.append(",".join(left))
	spawns.free()
	return [seen, native]


func _test_spawn_waits() -> void:
	_entered += 1
	# The refills themselves warn about a point with no weapon; only their timing is read.
	var script := _spawn_run(false)
	var native := _spawn_run(true)
	_check(native[1], "sv_native_spawn_waits 1: GSSimDeadlines holds the waits")
	_check(not script[1], "sv_native_spawn_waits 0: the script walks them")
	_check(script[0][0] == "p0,p1,p2" and script[0][15] == "p0,p2" and script[0][29] == "", "the waits end in turn", str(script[0]))
	_check(native[0] == script[0], "each point refills on the script's step", "script %s native %s" % [script[0], native[0]])
	_completed += 1


## Capture the flag, walked from a seed, with `sv_native_objectives` at [param mode]: [flags and scores of every tick, ticks fed from the world, captures, takes, quiet ticks stepped].
func _flags_run(mode: int) -> Array:
	_set_all(true)
	FcSideLoops.objectives = mode
	_games += 1
	var game := FcGame.new()
	game.name = "Flags_side_%d" % _games
	game.tick_rate = TICK_RATE
	game.headless = true
	game.register_service = false
	game.mode = FcMode.capture_the_flag(100)
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.match_node.rules.min_players = 1
	game.freeze_sec = 0.0
	game.start(0)
	var players: Array[FcPlayer] = []
	for i in BOTS:
		var made := game.add_player(100 + i, "P%d" % i)
		if made.ok:
			players.append(made.value)
	for i in TICK_RATE * 5:
		if game.match_node.is_live():
			break
		game.tick({})
	FcObjectiveFeed.fed = 0
	FcObjectiveFeed.stepped = 0
	var ctf: GSObjectiveCtf = game.objectives.ctf
	var rng := RandomNumberGenerator.new()
	rng.seed = 24
	var spots := PackedVector3Array()
	var _s := spots.resize(players.size())
	var seen := PackedStringArray()
	var takes := 0
	var kind := GSDamageType.new()
	kind.id = &"bullet"
	for step in 600:
		for i in players.size():
			# A new place now and then: a stand, or the middle.
			if step % 20 == 0:
				var flag: GSObjectiveFlag = ctf.flags()[rng.randi_range(0, ctf.flags().size() - 1)]
				spots[i] = flag.def.area.centre + Vector3(rng.randf_range(-3.0, 3.0), 0.0, rng.randf_range(-3.0, 3.0)) if rng.randf() < 0.8 else Vector3(i, 0.1, 0.0)
			if players[i].health.alive:
				players[i].controller.state.position = spots[i]
				players[i].controller.state.velocity = Vector3.ZERO
		if step % 90 == 89:
			var hit := players[step / 90 % players.size()].health
			hit.invulnerable_until_tick = -1
			var _hurt := hit.apply(GSDamage.make(players[0].player_id, players[step / 90 % players.size()].player_id, 1000.0, kind))
		game.tick({})
		var row := PackedStringArray()
		for flag: GSObjectiveFlag in ctf.flags():
			takes += int(flag.carrier != "")
			var _r := row.append("%d %s %s" % [int(flag.state), flag.carrier, flag.position().snappedf(0.001)])
		var _t := seen.append("%s %s" % [" ".join(row), ctf.scores])
	var captures := 0
	for team: Variant in ctf.scores:
		captures += int(ctf.scores[team])
	var out := [seen, FcObjectiveFeed.fed, captures, takes, FcObjectiveFeed.stepped]
	await _drop(game)
	return out


func _test_objectives() -> void:
	_entered += 1
	var was := FcSideLoops.objectives
	var script := await _flags_run(0)
	var native := await _flags_run(2)
	var quiet := await _flags_run(1)
	FcSideLoops.objectives = was
	FcSideLoops.apply_objectives(false)
	_check(int(script[2]) > 0 and int(script[3]) > 0, "flags were taken and brought home (%d captures)" % script[2])
	_check(native[0] == script[0], "flags, carriers and scores are the script's on every tick", "first differing tick %d" % _first_diff(script[0], native[0]))
	_check(int(native[1]) > 500, "sv_native_objectives 2: GSSimWorld fed the ticks (%d)" % native[1])
	_check(quiet[0] == script[0], "and with 1, the quiet ticks stepped", "first differing tick %d" % _first_diff(script[0], quiet[0]))
	_check(int(quiet[4]) > 200 and int(quiet[1]) == 0, "sv_native_objectives 1: GSSimWorld stepped the quiet ticks (%d)" % quiet[4])
	_check(int(script[1]) == 0 and int(script[4]) == 0, "sv_native_objectives 0: neither", "%s %s" % [script[1], script[4]])
	_completed += 1


func _solid(parent: Node3D, size: Vector3, at: Vector3, layer: int) -> void:
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = size
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.position = at
	body.add_child(shape)
	parent.add_child(body)


## Flags thrown about a physics room with a glass cell in its middle, each step flown both ways: the box map above has no physics trace.
func _test_flag_flight() -> void:
	_entered += 1
	var room := Node3D.new()
	add_child(room)
	_solid(room, Vector3(20, 1, 20), Vector3(0, -0.5, 0), 1)
	_solid(room, Vector3(20, 1, 20), Vector3(0, 5.5, 0), 1)
	for side: float in [-1.0, 1.0]:
		_solid(room, Vector3(1, 6, 20), Vector3(10.0 * side, 2.5, 0), 1)
		_solid(room, Vector3(20, 6, 1), Vector3(0, 2.5, 10.0 * side), 1)
		_solid(room, Vector3(0.2, 6, 4), Vector3(2.0 * side, 2.5, 0), 2)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var trace := FcGlassTrace.new()
	trace.bind(room.get_world_3d())
	trace.collision_mask = 1
	var cell := GSMapGlassSight.new()
	cell.glass_mask = 2
	cell.world_mask = 1
	cell.centre = Vector3(0, 1, 0)
	cell.radius = 3.0
	cell.block_shots = true
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var flown := 0
	var rests := 0
	var wrong := ""
	for throw in 200:
		trace.glass = cell if throw % 2 == 1 else null
		var at := Vector3(rng.randf_range(-1.5, 1.5), rng.randf_range(0.0, 3.0), rng.randf_range(-1.5, 1.5))
		var vel := Vector3(rng.randf_range(-12, 12), rng.randf_range(-3, 8), rng.randf_range(-12, 12))
		for step in 300:
			var flight: Object = trace.flag_flight(PackedFloat64Array([FcFlagCarry.GRAVITY, FcFlagCarry.FRICTION, FcFlagCarry.BOUNCE, FcFlagCarry.RADIUS, FcFlagCarry.BODY_UP]))
			if flight == null:
				break
			var script := FcFlagCarry.fly(trace, at, vel, 1.0 / TICK_RATE)
			var native: PackedVector3Array = flight.fly(at, vel, 1.0 / TICK_RATE)
			flown += 1
			if wrong == "" and (native[0] != script[0] or native[1] != script[1] or (native[2].x != 0.0) != script[2]):
				wrong = "throw %d step %d: %s against %s" % [throw, step, native, script]
			at = script[0]
			vel = script[1]
			if script[2]:
				rests += 1
				break
	room.queue_free()
	_check(flown > 2000 and rests > 100, "GameSpice Sim flew dropped flags (%d steps, %d came to rest)" % [flown, rests])
	_check(flown > 0 and wrong == "", "each step where the script's fly puts it", wrong)
	_completed += 1

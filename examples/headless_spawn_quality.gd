extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")

## What a free-for-all and Gun Game spawn actually does to the player who lands: how close the nearest enemy is,
## whether an enemy can see the spot, how often two spawns of one round start clump, and how soon a spot repeats.
##
## Two scenarios per map and mode: `steady` (one random player respawns while the rest stand where they are, as in a
## live match) and `roundstart` (everybody is put back in one go, as at a round reset). Every number is printed as a
## METRIC line so a before and an after can be diffed; the checks are the bounds the fix has to keep.
## Arguments after `--` are map ids; `SPAWN_MODES` (comma list of ffa, gungame) and `SPAWN_PLAYERS` override the defaults.
const DEFAULT_MAPS: Array[StringName] = [&"crackhouse", &"blackhawkdown", &"dm-morpheus", &"gg-woods", &"dm-overwatch", &"gg-garage", &"aim-forts"]
const NEAR := 10.0
const CLUMP := 8.0
const REPEAT_WINDOW := 4
const STEADY_RESPAWNS := 240
const ROUND_STARTS := 16
## A map with fewer sites than this per player cannot keep twelve players apart whatever the pick does (crackhouse has 4, gg-woods 2.7): the
## crowd checks (sight, nearness, clumping, fallback, cluster) hold only on a roomy map. A crowded one still prints its METRIC lines, and its
## fell_back count is the loud report that the map needs more spawn points.
const ROOMY_SITES_PER_PLAYER := 5
## A map topped up with generated sites gets the clump check only: a small arena still puts players near each other (aim-forts, gg-garage),
## which the METRIC lines keep reporting.
const TOPPED_CLUMP := 0.15
## Arenas too small to hold twelve players 8 m apart whatever the sites are; their clump stays a METRIC line only (nightly fc-ffa-gungame-spawn-audit-1).
const SMALL_ARENAS: Array[StringName] = [&"aim-forts", &"gg-garage"]

var _players := 12


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact spawn quality")
	var maps: Array[StringName] = []
	for a in OS.get_cmdline_user_args():
		maps.append(StringName(a))
	if maps.is_empty():
		maps = DEFAULT_MAPS
	var modes := (OS.get_environment("SPAWN_MODES") if OS.get_environment("SPAWN_MODES") != "" else "ffa,gungame").split(",")
	if OS.get_environment("SPAWN_PLAYERS") != "":
		_players = maxi(int(OS.get_environment("SPAWN_PLAYERS")), 2)
	_check_baked_read()
	var ran := 0
	for id in maps:
		if FcMap.by_id(id) == null:
			print("skip %s: not linked" % id)
			continue
		for m in modes:
			await _one(id, String(m))
			ran += 1
	_report_sections(maps.size() * modes.size(), ran, maps.size() * modes.size(), ran * 7 + 3)


## The converter's baked sites are read apart from the map's own spawns, in the same units and facing.
func _check_baked_read() -> void:
	var manifest := {"spawns": [{"origin": [0, 0, 0], "yaw": 0}], "ffa_spawns": [{"origin": [5250.0, 0.0, 0.0], "yaw": 90.0}]}
	var own := FcBspMap.spawns_of(manifest)
	var baked := FcBspMap.ffa_spawns_of(manifest)
	_check(own.size() == 1 and baked.size() == 1, "baked sites stay out of the map's own spawns")
	_check(baked.size() == 1 and absf(baked[0].origin.x - 100.0) < 0.1 and absf(baked[0].basis.get_euler().y - PI * 0.5) < 0.01, "a baked site reads in metres and radians")
	_check(FcBspMap.ffa_spawns_of({"spawns": []}).is_empty(), "a map without baked sites reads none")


func _make(map: FcMap, mode_name: String) -> FcGame:
	var game := FcGame.new()
	game.tick_rate = 64
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	game.mode = FcMode.gun_game_mode(false) if mode_name == "gungame" else FcMode.free_for_all(25)
	game.gungame_teams = false  # The spawn audit is the free-for-all pool; gun game defaults to two sides (2b8dcf54), which spawn on team points only.
	add_child(game)
	if not game.setup(map).ok:
		return null
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	for b in _players:
		var _a := game.add_player(b + 1, "P%d" % b)
	game.start(0)
	game.tick({})
	return game


func _pos(game: FcGame, id: int) -> Vector3:
	return game.player_for(id).controller.state.position


## Nearest other player, and whether any other player can see this one.
func _around(game: FcGame, id: int) -> Dictionary:
	var me := _pos(game, id)
	var nearest := INF
	var seen := false
	for o in range(1, _players + 1):
		if o == id:
			continue
		var at := _pos(game, o)
		nearest = minf(nearest, at.distance_to(me))
		if not seen and game.player_stack._can_see_site(at, me):
			seen = true
	return {"near": nearest, "seen": seen}


func _one(id: StringName, mode_name: String) -> void:
	var map: FcMap = FcMap.by_id(id)
	var game := _make(map, mode_name)
	if game == null:
		_check(false, "%s %s sets up" % [id, mode_name])
		return
	var tag := "%s/%s" % [id, mode_name]
	var points: int = game.player_stack.spawns.sites().size()
	var st := _steady(game, tag, points)
	var ro := _roundstart(game, tag)
	var steady_seen: float = st[0]
	var steady_near: float = st[1]
	var steady_repeat: float = st[2]
	var round_clump: float = ro[0]
	var rfell: int = ro[1]
	var worst_cluster: int = ro[2]
	var authored := 0
	for site in game.player_stack.spawns.sites():
		if site.source != GSSpawnFloorSampler.GENERATED:
			authored += 1
	var roomy := authored >= ROOMY_SITES_PER_PLAYER * _players
	var topped := not roomy and not SMALL_ARENAS.has(id) and points >= ROOMY_SITES_PER_PLAYER * _players
	_check(not topped or round_clump <= TOPPED_CLUMP, "%s: generated sites keep a round start spread" % tag, "%.2f%%" % (round_clump * 100.0))
	_check(not roomy or steady_seen <= 0.25, "%s: few spawns are in an enemy's sight" % tag, "%.1f%%" % (steady_seen * 100.0))
	_check(not roomy or steady_near <= 0.40, "%s: few spawns land near an enemy" % tag, "%.1f%%" % (steady_near * 100.0))
	_check(steady_repeat <= 0.10 or points <= REPEAT_WINDOW * 2, "%s: a spot does not repeat inside the last %d" % [tag, REPEAT_WINDOW], "%.1f%%" % (steady_repeat * 100.0))
	_check(not roomy or round_clump <= 0.10, "%s: a round start does not clump" % tag, "%.2f%%" % (round_clump * 100.0))
	_check(not roomy or rfell == 0, "%s: nothing fell back" % tag, "%d" % rfell)
	_check(not roomy or worst_cluster <= 3, "%s: no more than three players within %d m at round start" % [tag, int(CLUMP)], "%d" % worst_cluster)
	game.free()


## One player at a time: [seen, near, repeat] shares.
func _steady(game: FcGame, tag: String, points: int) -> Array[float]:
	var rs := 1
	var n := 0
	var near_n := 0
	var seen_n := 0
	var both_n := 0
	var clump_n := 0
	var repeat_n := 0
	var fell := 0
	var dist_sum := 0.0
	var dist_min := INF
	var recent: Array[String] = []
	var used := {}
	for i in STEADY_RESPAWNS:
		rs = (rs * 1103515245 + 12345) & 0x7fffffff
		var who := 1 + (rs >> 8) % _players
		var _r := game.respawn_player(who)
		var ch: GSSpawnChoice = game.player_stack.spawns.last_choice()
		if ch == null:
			continue
		var sid := String(ch.site_id())
		var a := _around(game, who)
		n += 1
		dist_sum += float(a.near)
		dist_min = minf(dist_min, float(a.near))
		near_n += 1 if float(a.near) < NEAR else 0
		seen_n += 1 if a.seen else 0
		both_n += 1 if a.seen and float(a.near) < 2.0 * NEAR else 0
		clump_n += 1 if float(a.near) < CLUMP else 0
		repeat_n += 1 if recent.has(sid) else 0
		fell += 1 if ch.fell_back else 0
		used[sid] = true
		recent.append(sid)
		if recent.size() > REPEAT_WINDOW:
			recent.remove_at(0)
		if i % 4 == 3:
			game.tick({})
	var steady_seen := float(seen_n) / maxf(n, 1)
	var steady_near := float(near_n) / maxf(n, 1)
	var steady_repeat := float(repeat_n) / maxf(n, 1)
	print("METRIC %s steady: n=%d points=%d used=%d mean_enemy_dist=%.1f min_enemy_dist=%.1f seen=%.1f%% near<%dm=%.1f%% seen_and_<%dm=%.1f%% clump<%dm=%.1f%% repeat_last%d=%.1f%% fell_back=%d" % [
		tag, n, points, used.size(), dist_sum / maxf(n, 1), dist_min, steady_seen * 100.0, int(NEAR), steady_near * 100.0,
		int(2 * NEAR), float(both_n) / maxf(n, 1) * 100.0, int(CLUMP), float(clump_n) / maxf(n, 1) * 100.0,
		REPEAT_WINDOW, steady_repeat * 100.0, fell])

	return [steady_seen, steady_near, steady_repeat]


## Everybody at once, round after round: [clumped pair share, fell back count, worst cluster].
func _roundstart(game: FcGame, tag: String) -> Array:
	var pairs := 0
	var clumped_pairs := 0
	var seen_pairs := 0
	var worst_cluster := 0
	var rn := 0
	var rfell := 0
	var rseen := 0
	var rnear_sum := 0.0
	var rrepeat := 0
	var prev_round := {}
	for r in ROUND_STARTS:
		game.tick({})
		var this_round := {}
		for b in _players:
			var _r := game.respawn_player(b + 1)
			var ch: GSSpawnChoice = game.player_stack.spawns.last_choice()
			if ch != null:
				rfell += 1 if ch.fell_back else 0
				this_round[b] = String(ch.site_id())
				rrepeat += 1 if prev_round.get(b, "") == String(ch.site_id()) else 0
		prev_round = this_round
		for b in _players:
			var a := _around(game, b + 1)
			rn += 1
			rseen += 1 if a.seen else 0
			rnear_sum += float(a.near)
			var members := 0
			for o in _players:
				if o == b:
					continue
				var d := _pos(game, b + 1).distance_to(_pos(game, o + 1))
				if d < CLUMP:
					members += 1
					if o > b:
						clumped_pairs += 1
				if o > b:
					pairs += 1
					if game.player_stack._can_see_site(_pos(game, o + 1), _pos(game, b + 1)):
						seen_pairs += 1
			worst_cluster = maxi(worst_cluster, members + 1)
	var round_clump := float(clumped_pairs) / maxf(pairs, 1)
	print("METRIC %s roundstart: rounds=%d mean_nearest=%.1f seen=%.1f%% clumped_pairs<%dm=%.2f%% (%d of %d) worst_cluster=%d same_spot_as_last_round=%.1f%% fell_back=%d" % [
		tag, ROUND_STARTS, rnear_sum / maxf(rn, 1), float(rseen) / maxf(rn, 1) * 100.0, int(CLUMP), round_clump * 100.0,
		clumped_pairs, pairs, worst_cluster, float(rrepeat) / maxf(rn, 1) * 100.0, rfell])

	return [round_clump, rfell, worst_cluster]

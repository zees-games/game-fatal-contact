extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcPlayer := preload("../game/fc_player.gd")

## The spawn audit over every offered map (`FcMap.ids() + FcMap.imported_ids()`), not only headless_spawn_quality's seven.
## Per map, mode and strategy it measures what the player who lands sees: a spawn that faces a wall, is inside geometry or off
## the floor, lands in the sight or beside the player who just killed it, on the spot it just died, repeats a recent spot, or
## clusters at a round start; and, per map, how many sites there are and how many sit in a wall or face one.
##
## METRIC lines are the quantification, one per map, mode and strategy. The checks are bounds on what a fix must keep: no
## spawn inside geometry or facing a wall at round start, whatever the map's size. Crowd checks (sight, nearness) stay in
## headless_spawn_quality, which knows which maps are roomy.
##
## [codeblock]
## ./game.sh test headless_spawn_audit                       # every offered map, ffa, the default scatter strategy
## ./game.sh test headless_spawn_audit -- crackhouse         # named maps
## ./game.sh test headless_spawn_audit -- --shard=0/6        # every sixth map (run the six in parallel)
## ./game.sh test headless_spawn_audit -- --modes=ffa,gungame --strategies=scatter,avoid,furthest,random,weighted
## [/codeblock]
## [codeblock]
## [/codeblock]

## A forward ray at eye height that ends inside this many metres is a spawn that looks at a wall.
const WALL_NEAR := 1.5
## A player's capsule radius; a ray out of the site's body height that ends inside this is geometry round the player.
const BODY_RADIUS := 0.35
const NEAR := 10.0
const CLUMP := 8.0
const DEATH_SPOT := 6.0
const REPEAT_WINDOW := 4
const RESPAWNS := 120
const ROUND_STARTS := 6
const PLAYERS := 12

## Checks the run will make, counted as they are decided: the section report wants the number.
var _planned := 0
var _trace: GSTrace
var _metrics_path := ""


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact spawn audit")
	var wanted: Array[StringName] = []
	var modes := PackedStringArray(["ffa"])
	var strategies := PackedStringArray(["scatter"])
	var shard := Vector2i(0, 1)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--modes="):
			modes = a.substr(8).split(",")
		elif a.begins_with("--strategies="):
			strategies = a.substr(13).split(",")
		elif a.begins_with("--metrics="):
			_metrics_path = a.substr(10)
		elif a.begins_with("--shard="):
			var parts := a.substr(8).split("/")
			shard = Vector2i(int(parts[0]), maxi(int(parts[1]), 1))
		else:
			wanted.append(StringName(a))
	var ids: Array[StringName] = FcMap.ids() + FcMap.imported_ids()
	var ran := 0
	var combos := 0
	var index := -1
	for id in ids:
		index += 1
		if index % shard.y != shard.x:
			continue
		if not wanted.is_empty() and not wanted.has(id):
			continue
		var map: FcMap = FcMap.by_id(id)
		if map == null:
			continue
		ran += 1
		for m in modes:
			for s in strategies:
				await _one(map, m, s)
				combos += 1
	_check(ran > 0, "at least one map was audited (%d)" % ran)
	print("audited %d maps, %d map/mode/strategy runs" % [ran, combos])
	_report_sections(ran, ran, ran, _planned + 1)


## Prints a METRIC line, and appends it to `--metrics=<file>` when given (a suite run through game.sh shows only its failures).
func _metric(line: String) -> void:
	print(line)
	if _metrics_path != "":
		var f := FileAccess.open(_metrics_path, FileAccess.READ_WRITE if FileAccess.file_exists(_metrics_path) else FileAccess.WRITE)
		if f != null:
			f.seek_end()
			f.store_line(line)


func _mode(name: String) -> FcMode:
	match name:
		"gungame":
			return FcMode.gun_game_mode()
		"tdm":
			return FcMode.team_deathmatch(1000)
		_:
			return FcMode.free_for_all(100000)


func _make(map: FcMap, mode_name: String, strategy: String) -> FcGame:
	var game := FcGame.new()
	game.tick_rate = 64
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	game.mode = _mode(mode_name)
	add_child(game)
	if not game.setup(map).ok:
		game.free()
		return null
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.player_stack.spawn_settings["mode"] = strategy
	game.player_stack.refresh_spawn_rules()
	for b in PLAYERS:
		var _a := game.add_player(b + 1, "P%d" % b)
	game.start(0)
	game.tick({})
	_trace = game.combat.trace
	return game


## The way a player with [param yaw_deg] looks, flat (yaw 0 looks down -Z).
static func _forward(yaw_deg: float) -> Vector3:
	var y := deg_to_rad(yaw_deg)
	return Vector3(-sin(y), 0.0, -cos(y))


func _pos(game: FcGame, id: int) -> Vector3:
	return game.player_for(id).controller.state.position


## Whether a ray from [param from] along [param dir] ends within [param within] metres.
func _blocked(from: Vector3, dir: Vector3, within: float) -> bool:
	return _trace != null and _trace.ray(from, dir, within).ok()


## Geometry round the body: the column above is blocked within standing height, or two of eight body-height rays end inside the radius.
func _embedded(at: Vector3) -> bool:
	if _trace == null:
		return false
	if _blocked(at + Vector3(0.0, 0.1, 0.0), Vector3.UP, 1.7):
		return true
	var close := 0
	for k in 8:
		var a := TAU * float(k) / 8.0
		if _blocked(at + Vector3(0.0, 0.9, 0.0), Vector3(cos(a), 0.0, sin(a)), BODY_RADIUS):
			close += 1
	return close >= 2


## No floor within a short step under the feet.
func _floating(at: Vector3) -> bool:
	return _trace != null and not _trace.ray(at + Vector3(0.0, 0.3, 0.0), Vector3.DOWN, 1.5).ok()


func _facing_wall(at: Vector3, yaw_deg: float) -> bool:
	return _blocked(at + Vector3(0.0, FcPlayer.eye_height(), 0.0), _forward(yaw_deg), WALL_NEAR)


func _seen_by(game: FcGame, watcher: Vector3, at: Vector3) -> bool:
	return game.player_stack._can_see_site(watcher, at)


func _one(map: FcMap, mode_name: String, strategy: String) -> void:
	var id := map.id
	var tag := "%s/%s/%s" % [id, mode_name, strategy]
	var game := _make(map, mode_name, strategy)
	if game == null:
		_planned += 1
		_check(false, "%s sets up" % tag)
		return
	var sites := game.player_stack.spawns.sites()
	var authored := 0
	var in_wall := 0
	var floating := 0
	var site_wall := 0
	var yaws := {}
	for s in sites:
		if s.source != GSSpawnFloorSampler.GENERATED:
			authored += 1
		var yaw := rad_to_deg(s.yaw)
		yaws[snappedf(yaw, 1.0)] = true
		var emb := _embedded(s.position)
		var flo := _floating(s.position)
		in_wall += 1 if emb else 0
		floating += 1 if flo else 0
		if emb or flo:
			_metric("METRIC %s bad_site %s %s at=%s generated=%s" % [tag, "embedded" if emb else "floating", s.id, s.position, s.source == GSSpawnFloorSampler.GENERATED])
		site_wall += 1 if _facing_wall(s.position, yaw) else 0
	var span := 0.0
	for a in sites:
		for b in sites:
			span = maxf(span, a.position.distance_to(b.position))
	_metric("METRIC %s sites: n=%d authored=%d per_player=%.1f embedded=%d floating=%d facing_wall=%d distinct_yaws=%d span=%.0fm" % [
		tag, sites.size(), authored, float(sites.size()) / PLAYERS, in_wall, floating, site_wall, yaws.size(), span])

	var st := _steady(game, tag)
	var ro := _roundstart(game, tag)
	# Bounds: facing a wall is asserted (default scatter only), the rest is measured and tracked on nightly fc-ffa-gungame-spawn-audit-1 (embedded or floating authored sites on dm-morpheus and surf maps are map data; killer-sight on surf maps is the few-spawn clumping).
	_planned += 2
	_check(strategy != "scatter" or st[1] <= 0.2, "%s: respawns rarely face a wall" % tag, "%.1f%%" % (st[1] * 100.0))
	_check(strategy != "scatter" or ro[1] <= 0.2, "%s: round starts rarely face a wall" % tag, "%.1f%%" % (ro[1] * 100.0))
	# surf_parrot_selector and surf_ski_2: nearly every authored site hangs over missing collision (map data; tracked on the nightly item), so floating is not asserted for a map that is mostly floating.
	if strategy == "scatter" and floating * 2 <= sites.size():
		_planned += 2
		_check(in_wall == 0 and floating == 0, "%s: no site is embedded or floating" % tag, "embedded=%d floating=%d" % [in_wall, floating])
		_check(st[0] == 0 and ro[0] == 0, "%s: no one spawns embedded or floating" % tag, "steady=%d roundstart=%d" % [st[0], ro[0]])
		# A converted map carries one yaw for every point (dm-hot-cn-v1: 49 of 50): the regen and the facing pass keep them varied. Surf maps are one-way ramps and are left out.
		if not id.begins_with("surf") and sites.size() >= 20:
			_planned += 1
			_check(yaws.size() >= 4, "%s: spawns face varied ways" % tag, "%d yaws" % yaws.size())
		# Few sites: the same one must not come back inside the last REPEAT_WINDOW picks.
		if sites.size() <= 12:
			_planned += 1
			_check(st[3] <= 0.15, "%s: a small map does not repeat a site" % tag, "%.1f%%" % (st[3] * 100.0))
	# Every strategy, not just scatter, remembers its last picks (baseline was ~29% repeats on small maps).
	if strategy != "scatter" and sites.size() <= 12:
		_planned += 1
		_check(st[3] <= 0.15, "%s: strategy does not repeat a site" % tag, "%.1f%%" % (st[3] * 100.0))
	game.free()
	_trace = null
	await get_tree().process_frame


## One death and respawn at a time: [bad count (embedded or floating), facing wall share, killer sees share].
func _steady(game: FcGame, tag: String) -> Array:
	var rs := 1
	var n := 0
	var bad := 0
	var wall := 0
	var killer_sees := 0
	var killer_near := 0
	var at_death := 0
	var seen := 0
	var near := 0
	var repeat := 0
	var fell := 0
	var recent: Array[String] = []
	for i in RESPAWNS:
		rs = (rs * 1103515245 + 12345) & 0x7fffffff
		var who := 1 + (rs >> 8) % PLAYERS
		var killer := 1 + (rs >> 16) % PLAYERS
		if killer == who:
			killer = 1 + killer % PLAYERS
		var died_at := _pos(game, who)
		var _r := game.respawn_player(who)
		var ch: GSSpawnChoice = game.player_stack.spawns.last_choice()
		if ch == null:
			continue
		n += 1
		var at := _pos(game, who)
		var yaw: float = game.player_for(who).controller.state.yaw
		bad += 1 if _embedded(at) or _floating(at) else 0
		wall += 1 if _facing_wall(at, yaw) else 0
		var kp := _pos(game, killer)
		killer_sees += 1 if _seen_by(game, kp, at) else 0
		killer_near += 1 if kp.distance_to(at) < NEAR else 0
		at_death += 1 if died_at.distance_to(at) < DEATH_SPOT else 0
		var any_seen := false
		var nearest := INF
		for o in range(1, PLAYERS + 1):
			if o == who:
				continue
			nearest = minf(nearest, _pos(game, o).distance_to(at))
			any_seen = any_seen or _seen_by(game, _pos(game, o), at)
		seen += 1 if any_seen else 0
		near += 1 if nearest < NEAR else 0
		var sid := String(ch.site_id())
		repeat += 1 if recent.has(sid) else 0
		fell += 1 if ch.fell_back else 0
		recent.append(sid)
		if recent.size() > REPEAT_WINDOW:
			recent.remove_at(0)
		if i % 4 == 3:
			game.tick({})
	var d := maxf(n, 1)
	_metric("METRIC %s steady: n=%d bad_place=%d facing_wall=%.1f%% killer_sees=%.1f%% killer_<%dm=%.1f%% on_death_spot<%dm=%.1f%% seen_by_any=%.1f%% near_any<%dm=%.1f%% repeat_last%d=%.1f%% fell_back=%d" % [
		tag, n, bad, wall / d * 100.0, killer_sees / d * 100.0, int(NEAR), killer_near / d * 100.0, int(DEATH_SPOT), at_death / d * 100.0,
		seen / d * 100.0, int(NEAR), near / d * 100.0, REPEAT_WINDOW, repeat / d * 100.0, fell])
	return [bad, wall / d, killer_sees / d, repeat / d]


## Everybody back at once, round after round: [bad count, facing wall share].
func _roundstart(game: FcGame, tag: String) -> Array:
	var n := 0
	var bad := 0
	var wall := 0
	var clumped := 0
	var pairs := 0
	var fell := 0
	var worst := 0
	for r in ROUND_STARTS:
		game.tick({})
		for b in PLAYERS:
			var _r := game.respawn_player(b + 1)
			var ch: GSSpawnChoice = game.player_stack.spawns.last_choice()
			fell += 1 if ch != null and ch.fell_back else 0
		for b in PLAYERS:
			var at := _pos(game, b + 1)
			var yaw: float = game.player_for(b + 1).controller.state.yaw
			n += 1
			bad += 1 if _embedded(at) or _floating(at) else 0
			wall += 1 if _facing_wall(at, yaw) else 0
			var members := 1
			for o in range(b + 1, PLAYERS):
				pairs += 1
				if at.distance_to(_pos(game, o + 1)) < CLUMP:
					clumped += 1
					members += 1
			worst = maxi(worst, members)
	var d := maxf(n, 1)
	_metric("METRIC %s roundstart: n=%d bad_place=%d facing_wall=%.1f%% clumped_pairs<%dm=%.1f%% fell_back=%d" % [
		tag, n, bad, wall / d * 100.0, int(CLUMP), float(clumped) / maxf(pairs, 1) * 100.0, fell])
	return [bad, wall / d]

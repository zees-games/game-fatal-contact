extends "../examples/bot_map_base.gd"

## Bot playability of converted maps: a short 4 v 4 per map, one `PLAY <id> ...` line each and a `PLAYSUM`; exit 1 on any failure.
## Args after `--`: map ids, `--shard=i/n` over every imported map, `--seconds=45`.

const FcMapIo := preload("../game/fc_map_io.gd")

const BOTS := 8
## A living bot that neither fought nor left this radius for a whole window counts as stuck.
const STUCK_TICKS := 8 * TICK_RATE
const STUCK_RADIUS := 1.5
const FALL := 6.0
const REACH_SLACK := 8.0

var _seconds := 45.0
var _met := -1
var _tick := 0
var _env_deaths := 0
var _fought := {}
var _anchor := {}
var _since := {}
var _out := {}
var _floating := {}
var _fell := 0
var _stuck := 0
var _fell_at := Vector3.ZERO
var _stuck_at := Vector3.ZERO


func _run() -> void:
	var maps: Array[StringName] = []
	var shard := PackedStringArray()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shard="):
			shard = a.trim_prefix("--shard=").split("/")
		elif a.begins_with("--seconds="):
			_seconds = float(a.trim_prefix("--seconds="))
		else:
			maps.append(StringName(a))
	if maps.is_empty():
		var all := FcMap.imported_ids()
		for i in all.size():
			if shard.size() != 2 or i % int(shard[1]) == int(shard[0]):
				maps.append(all[i])
	var failed := 0
	for id in maps:
		if not await _one_map(id):
			failed += 1
	print("PLAYSUM maps=%d failed=%d" % [maps.size(), failed])
	get_tree().quit(1 if failed > 0 else 0)


func _one_map(id: StringName) -> bool:
	var probe: FcMap = FcMap.by_id(id)
	if probe == null:
		print("PLAY %s FAIL load" % id)
		return false
	var teamed := probe.modes.is_empty() or probe.modes.has("tdm") or probe.modes.has("cp") or probe.modes.has("ctf")
	var mode: FcMode = FcMode.team_deathmatch() if teamed else FcMode.free_for_all(1000)
	var started := Time.get_ticks_msec()
	var game := await _boot_map(id, BOTS, 0, mode)
	if game == null:
		print("PLAY %s FAIL setup" % id)
		return false
	var map: FcMap = probe
	# With no mover world every door is a wall, so routes and meetings would be measured on another map.
	if game.map_io == null and FcMapIo.half_world(map) != "":
		print("PLAY %s FAIL noworld (%s.bin is missing)" % [id, FcMapIo.half_world(map)])
		await _release(game)
		return false
	var surf := map.movement_profile == &"surf"
	_reset()
	for b in BOTS:
		var health := game.combat.health_of(b + 1)
		if health != null:
			health.damaged.connect(_on_damaged.bind(game, teamed))
			health.died.connect(_on_died)
	var minds := _make_minds(BOTS)
	var no_route := ""
	for t in int(_seconds * TICK_RATE):
		_tick = t + 1
		_tick_bots(game, minds, BOTS, _tick)
		if t == 2 * TICK_RATE:
			no_route = _routes(game, teamed)
		for b in BOTS:
			_watch(game, map, b, t)
		if t % 256 == 0:
			await get_tree().process_frame
	var floats := _floating.values().count(true)
	var why := _why(no_route, floats)
	print("PLAY %s %s surf=%d team=%d met=%.1f env=%d fell=%d stuck=%d float=%d route=%s fell_at=%s stuck_at=%s ms=%d %s" % [
		id, "ok" if why.is_empty() else "FAIL", int(surf), int(teamed), float(_met) / TICK_RATE if _met >= 0 else -1.0,
		_env_deaths, _fell, _stuck, floats, "ok" if no_route == "" else no_route,
		str(_fell_at.snappedf(0.1)).replace(" ", ""), str(_stuck_at.snappedf(0.1)).replace(" ", ""),
		Time.get_ticks_msec() - started, ",".join(why)])
	await _release(game)
	return why.is_empty()


func _reset() -> void:
	_met = -1
	_env_deaths = 0
	_fell = 0
	_stuck = 0
	_fell_at = Vector3.ZERO
	_stuck_at = Vector3.ZERO
	for d: Dictionary in [_fought, _anchor, _since, _out, _floating]:
		d.clear()


## One bot, one tick: did it start off the floor, leave the map, or stop moving.
func _watch(game: FcGame, map: FcMap, b: int, t: int) -> void:
	var p := game.player_for(b + 1)
	var health := game.combat.health_of(b + 1)
	if p == null or health == null or not health.alive:
		_anchor.erase(b)
		return
	var at: Vector3 = p.controller.state.position
	if t < 2 * TICK_RATE and map.movement_profile != &"surf":
		if p.controller.state.is_grounded():
			_floating[b] = false
		elif not _floating.has(b):
			_floating[b] = true
	var reach := map.extent + REACH_SLACK
	var outside := at.y < map.floor_y - FALL or absf(at.x) > reach or absf(at.z) > reach or not is_finite(at.x + at.y + at.z)
	if outside and not _out.has(b):
		_fell += 1
		_fell_at = at
		_out[b] = true
	elif not outside:
		_out.erase(b)
	if not _anchor.has(b) or at.distance_to(_anchor[b]) > STUCK_RADIUS or _fought.has(b + 1):
		_anchor[b] = at
		_since[b] = t
		_fought.erase(b + 1)
	elif t - int(_since[b]) >= STUCK_TICKS:
		_stuck += 1
		_stuck_at = at
		_since[b] = t


func _why(no_route: String, floats: int) -> PackedStringArray:
	var why := PackedStringArray()
	if no_route != "":
		why.append("noroute")
	if _met < 0:
		why.append("nevermet")
	if _fell > 0:
		why.append("fell")
	if _env_deaths >= 4:
		why.append("envdeaths")
	if _stuck >= 3:
		why.append("stuck")
	if floats >= 2:
		why.append("floating")
	return why


## "" when the nav joins the first bot and every other one it should meet, one way or the other, else how many it does not.
func _routes(game: FcGame, teamed: bool) -> String:
	var from := game.player_for(1)
	if from == null:
		return "nobot"
	var tried := 0
	var missed := 0
	for b in range(1, BOTS):
		var to := game.player_for(b + 1)
		if to == null or (teamed and game.team_of(b + 1) == game.team_of(1)):
			continue
		tried += 1
		var goal: Vector3 = to.controller.state.position
		# a spawn left only by a drop is reached by nobody: the pair still meets when its side can come down
		if not _leads(from.controller.state.position, goal) and not _leads(goal, from.controller.state.position):
			missed += 1
	return "" if missed == 0 else "%d/%d" % [missed, tried]


func _leads(from: Vector3, to: Vector3) -> bool:
	var path := _world.route(from, to)
	return not path.is_empty() and path[path.size() - 1].distance_to(to) <= 6.0


func _on_damaged(damage: GSDamage, game: FcGame, teamed: bool) -> void:
	if damage.attacker <= 0 or damage.attacker == damage.victim:
		return
	_fought[damage.attacker] = true
	_fought[damage.victim] = true
	if _met < 0 and (not teamed or game.team_of(damage.attacker) != game.team_of(damage.victim)):
		_met = _tick


func _on_died(damage: GSDamage) -> void:
	if damage.attacker <= 0 or damage.attacker == damage.victim:
		_env_deaths += 1

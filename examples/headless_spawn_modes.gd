extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcSpawnModes := preload("../maps/fc_spawn_modes.gd")

## A world doc's per-spawn `modes` tags keep spawns out of the other modes (maps/fc_spawn_modes.gd). Per linked FFA / GunGame map: its own world doc,
## half the spawns tagged gungame-only, must leave the other half in ffa and all of them in gungame; an untagged doc changes nothing; `disabled` drops
## a spawn everywhere; tags that would empty the map keep every spawn; and a real game set up on the untagged map registers every spawn.
const MAPS: Array[StringName] = [&"crackhouse", &"gg-woods", &"dm-morpheus"]


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact spawn modes")
	var ran := 0
	for id in MAPS:
		if FcMap.by_id(id) == null:
			print("skip %s: not linked" % id)
			continue
		ran += 1
		_one(id)
	_check(ran > 0, "at least one FFA / GunGame map is linked")
	_check(FcSpawnModes.apply(FcMap.dm_box(), "ffa", []) == 0, "a map with no world doc keeps its spawns")
	_report(1 + 1 + ran * 9)


func _records(map: FcMap) -> Array:
	return FcSpawnModes.world_spawns_of(map, FcBspMap.world_prefix(String(map.id), map.manifest_path.get_base_dir()))


func _one(id: StringName) -> void:
	var map: FcMap = FcMap.by_id(id)
	var records := _records(map)
	var n := map.spawns.size()
	_check(records.size() > 1, "%s: the world doc lists its spawns" % id, "%d records, %d spawns" % [records.size(), n])
	_check(FcSpawnModes.apply(map, "ffa", records) == 0 and map.spawns.size() == n, "%s: an untagged doc keeps every spawn" % id)

	var tagged: Array = []
	var gg_only := 0
	for i in records.size():
		var rec: Dictionary = (records[i] as Dictionary).duplicate()
		if i % 2 == 0:
			rec["modes"] = ["gungame"]
			gg_only += 1
		tagged.append(rec)
	var ffa: FcMap = FcMap.by_id(id)
	var dropped := FcSpawnModes.apply(ffa, "ffa", tagged)
	_check(dropped > 0 and dropped <= gg_only and ffa.spawns.size() == n - dropped,
		"%s: gungame-only spawns leave ffa" % id, "%d of %d dropped, %d tagged" % [dropped, n, gg_only])
	_check(ffa.spawn_tags.size() == ffa.spawns.size(), "%s: and the team tags stay in step" % id)
	var gg: FcMap = FcMap.by_id(id)
	_check(FcSpawnModes.apply(gg, "gungame", tagged) == 0 and gg.spawns.size() == n, "%s: gungame keeps them all" % id)

	var one_off: Array = records.duplicate(true)
	(one_off[0] as Dictionary)["disabled"] = true
	var dis: FcMap = FcMap.by_id(id)
	_check(FcSpawnModes.apply(dis, "gungame", one_off) == 1 and dis.spawns.size() == n - 1, "%s: a disabled spawn leaves every mode" % id)

	(one_off[0] as Dictionary)["classname"] = "info_player_teamspawn"
	var later: FcMap = FcMap.by_id(id)
	_check(FcSpawnModes.apply(later, "cp", one_off, true) == 0 and FcSpawnModes.apply(FcMap.by_id(id), "gungame", one_off) == 1,
		"%s: a later stage's team spawn stays in a team mode, and only there" % id)

	var off: Array = []
	for v: Variant in records:
		var rec: Dictionary = (v as Dictionary).duplicate()
		rec["modes"] = ["cp"]
		off.append(rec)
	var none: FcMap = FcMap.by_id(id)
	_check(FcSpawnModes.apply(none, "ffa", off) == 0 and none.spawns.size() == n, "%s: tags that would empty the map keep every spawn" % id)

	var game := _game(FcMap.by_id(id), FcMode.free_for_all())
	_check(game != null and game.map.spawns.size() == n, "%s: a free-for-all sets up on every spawn" % id,
		"no game" if game == null else "%d of %d" % [game.map.spawns.size(), n])
	if game != null:
		game.queue_free()


func _game(map: FcMap, mode: FcMode) -> FcGame:
	var game := FcGame.new()
	game.tick_rate = 64
	game.headless = true
	game.is_authority = true
	game.register_service = false
	game.mode = mode
	add_child(game)
	if not game.setup(map).ok:
		return null
	return game


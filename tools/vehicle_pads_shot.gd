extends "vehicle_play.gd"

## A map's own vehicle spots as a match spawns them: each vehicle filmed where it came to rest.
## `godot --path . --script tools/vehicle_pads_shot.gd -- --map cp-orange-x3 --bots 31`


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	for i in 80:
		await _wait(0.25)
		game = client.get("game")
		if game != null and game.map != null and client.get("player") != null:
			break
	var _changed = game.change_map(load("res://maps/fc_map.gd").by_id(StringName(_map)))
	await _wait(3.0)
	var gate: Object = client.get("gate")
	for i in 240:
		if gate == null or gate.call(&"is_open"):
			break
		await _wait(0.25)
	me = client.get("player")
	me.health.invulnerable = true
	for id in game.player_ids():
		if id != me.player_id:
			game.player_for(id).set_meta(&"bot_scripted", true)
	game.vehicles_on = true
	game.sync_vehicles()
	await _wait(8.0)
	veh = game.vehicles
	var doc := str(load("res://game/fc_map_edit.gd").pads_doc(game))
	var beside := doc.get_basename() + ".pads.json"
	print("vehicle_pads_shot: map '%s' manifest '%s' doc '%s' pads file %s, %d read, layer %s, players %d" % [game.map.id, game.map.manifest_path, doc, FileAccess.file_exists(beside), veh.pads.get_script().read_world(doc).size() if veh != null and veh.pads != null else -1, load("res://game/fc_map_layer.gd").pads(String(game.map.id)) != null, game.player_ids().size()])
	_cam = Camera3D.new()
	_cam.fov = 70.0
	root.add_child(_cam)
	var all: Array = veh.all_vehicles()
	_check(not all.is_empty(), "%s spawned %d vehicles for %d players" % [_map, all.size(), game.player_ids().size()])
	var n := 0
	for v: Object in all:
		n += 1
		var at: Vector3 = v.position()
		var down := _ray(at + Vector3.UP * 0.5, at + Vector3.DOWN * 30.0)
		var near := INF
		for id in game.player_ids():
			near = minf(near, game.player_for(id).position.distance_to(at))
		_check(v.node.global_basis.y.y > 0.9 and v.speed() < 1.0, "%d %s at %s up.y %.2f speed %.1f floor %.2f m below, nearest player %.1f m, health %s" % [n, v.def.id, at, v.node.global_basis.y.y, v.speed(), INF if down.is_empty() else at.y - (down.position as Vector3).y, near, v.health])
		await _outside("pad_%02d_%s" % [n, v.def.id], at, 9.0, 5.0)
	print("vehicle_pads_shot: %d FAIL" % _fails)
	quit(1 if _fails > 0 else 0)

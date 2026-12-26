extends GSGameCheckSuite

## FC's wiring of the world-doc editor (Shift+F9, `world_edit`): the loaded map's converted world json, FC's modes as the 1..9 tags, a built-in map that has no world refused cleanly, and a world json opening with its panel and closing again. Skips when gs-workbench or gs-spawn is not linked.

const FcGame := preload("../game/fc_game.gd")
const FcMapEdit := preload("../game/fc_map_edit.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const CHECKS := 15
const ROOT := "user://fc_map_world_edit_test"


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _run() -> void:
	print("arena: map world edit")
	if not GSGameMapEditMode.available() or not GSGameMapEditMode.world_available():
		print("gs-workbench or gs-spawn is not linked: skipped")
		get_tree().quit(0)
		return
	var tags := FcMapEdit.world_mode_tags()
	_check(tags.has("ffa") and tags.has("tdm") and tags.has("ctf"), "the 1..9 tags are FC's modes", ", ".join(tags))
	var game := FcGame.new()
	game.tick_rate = 30
	game.headless = true
	game.register_service = false
	add_child(game)
	var ready := game.setup(FcMap.dm_atrium())
	_check(ready.ok, "the match sets up", str(ready.error))
	game.start(0)
	_check(FcMapEdit.world_doc(game) == "", "a built-in map has no world json")
	_check(FcMapEdit.world_doc(null) == "", "nor does no game")
	var converted := ""
	for id: StringName in FcMap.imported_ids():
		var prefix := FcBspMap.world_prefix(String(id))
		if not prefix.is_empty():
			converted = prefix + ".json"
			break
	_check(converted == "" or FileAccess.file_exists(converted), "a converted map's world json is where world_prefix says", converted if converted != "" else "no converted map linked")
	var wb := GSGameWorkbench.new()
	wb.panel_mode = 1
	wb.accounts = false
	wb.config = {"panel": false}
	wb.listen_host_fn = func() -> bool: return true
	wb.add_set(game.player_stack.spawn_overrides, "Spawn points (per map)")
	add_child(wb)
	_check(wb.start().ok and wb.api != null, "the workbench starts")
	var cam := Camera3D.new()
	game.add_child(cam)
	var mode := FcMapEdit.attach(self, wb, game, func() -> Camera3D: return cam)
	_check(mode != null and mode.world_doc_fn.is_valid() and mode.world_mode_tags == tags, "the mode attaches with the world hooks")
	_vehicle_pads(mode, game)
	var refused := mode.toggle_world()
	_check(not refused.ok and not mode.is_world_active(), "Shift+F9 on a map without a world changes nothing", str(refused.error))
	_check(not FcMapEdit.bind_console(mode, null), "no console, no world_edit command")
	var path := _fixture()
	mode.world_doc_fn = func() -> String: return path
	var opened := mode.toggle_world()
	_check(opened.ok and mode.is_world_active() and mode.world_panel != null, "Shift+F9 opens the world json with its panel", str(opened.error))
	_check(mode.toggle_world().ok and not mode.is_world_active(), "and closes it")
	game.free()
	wb.free()
	_report(CHECKS)


## A small converted world (three spawns) in user://, standing in for a linked map's.
func _fixture() -> String:
	DirAccess.make_dir_recursive_absolute(ROOT + "/worlds/t1")
	var path := ROOT + "/worlds/t1/t1.json"
	DirAccess.remove_absolute(ROOT + "/worlds/t1/t1.edits.json")
	var doc := {"format": "gs-bsp-mesh", "map": "t1", "meshes": [{"kept": true}],
		"spawns": [
			{"at": [0.0, 0.0, 0.0], "classname": "info_player_teamspawn", "targetname": "", "team": "red", "yaw": 0.0},
			{"at": [10.0, 0.0, 0.0], "classname": "info_player_teamspawn", "targetname": "", "team": "blue", "yaw": 180.0},
			{"at": [0.0, 0.0, 10.0], "classname": "info_player_deathmatch", "targetname": "", "team": "any", "yaw": 90.0}],
		"control_points": [], "volumes": [], "entities": []}
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(doc, "\t"))
	f.close()
	return path


## A built-in map has no world json: its Vehicles tab is there all the same, and a saved pad is what a match reads.
func _vehicle_pads(mode: GSGameMapEditMode, game: FcGame) -> void:
	var pads: RefCounted = mode.find_provider("vehicle_pads")
	if pads == null:
		print("gs-vehicle is not linked: vehicle pads skipped")
		return
	_check(str(pads.call(&"refuse_reason")) == "", "a built-in map has the Vehicles tab", str(pads.call(&"refuse_reason")))
	var doc := FcMapEdit.pads_doc(game)
	var file := doc.get_basename() + ".pads.json"
	var kept := FileAccess.get_file_as_string(file) if FileAccess.file_exists(file) else ""
	DirAccess.remove_absolute(file)
	pads.call(&"attach", {})
	var made := str(pads.call(&"create", "random", Vector3(1.0, 0.0, 2.0), Vector3.FORWARD))
	_check(made != "" and str(pads.call(&"save")) == "", "a pad is placed and saved", file)
	var script: GDScript = load("res://addons/gs_vehicle/runtime/gs_vehicle_pads.gd")
	_check((script.call(&"read_world", doc) as Array).size() == 1, "the match reads it back")
	pads.call(&"remove", made)
	pads.call(&"save")
	_check((script.call(&"read_world", doc) as Array).is_empty(), "and its removal stays")
	pads.call(&"detach")
	DirAccess.remove_absolute(file)
	if kept != "":
		FileAccess.open(file, FileAccess.WRITE).store_string(kept)

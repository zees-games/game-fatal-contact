extends GSGameCheckSuite

## Map weapons in a running match: the editor's W tool places one through the workbench api, the match lays it out at once, a taken one comes back after its respawn time.

const FcGame := preload("../game/fc_game.gd")
const FcMapEdit := preload("../game/fc_map_edit.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMapLayer := preload("../game/fc_map_layer.gd")
const CHECKS := 13
var ROOT := "user://fc_weapon_spawns_test_%d" % Time.get_ticks_usec()


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _run() -> void:
	print("arena: weapon spawns")
	if not GSGameMapEditMode.available():
		print("gs-workbench is not linked: skipped")
		get_tree().quit(0)
		return
	var game := FcGame.new()
	game.tick_rate = 30
	game.headless = true
	game.register_service = false
	add_child(game)
	_check(game.setup(FcMap.dm_atrium()).ok, "the match sets up")
	game.start(0)
	var stack := game.player_stack
	stack.spawn_overrides.roots = PackedStringArray([ROOT])
	stack.weapon_spawn_overrides.roots = PackedStringArray([ROOT])
	var wb := GSGameWorkbench.new()
	wb.panel_mode = 1
	wb.accounts = false
	wb.config = {"panel": false}
	wb.listen_host_fn = func() -> bool: return true
	wb.add_set(stack.spawn_overrides, "Spawn points (per map)")
	wb.add_set(stack.weapon_spawn_overrides, "Map weapons (per map)")
	add_child(wb)
	_check(wb.start().ok, "the workbench starts over both sets")
	(wb.api.get("runtime") as Object).set("save_root", ROOT)
	var cam := Camera3D.new()
	game.add_child(cam)
	var sites := stack.spawns.sites()
	cam.global_position = (sites[0].position if not sites.is_empty() else Vector3.ZERO) + Vector3(2.5, 3.0, 0.0)
	var mode := FcMapEdit.attach(self, wb, game, func() -> Camera3D: return cam)
	_check(mode != null and mode.toggle().ok, "the editor opens")
	var drops := game.weapon_drops
	var spawns := game.weapon_spawns
	_check(drops != null and spawns != null, "the server has the weapon layer and the spawns")
	var before := drops.count()
	mode.editor.call("_tool_key", KEY_W)
	var id: String = mode.editor.call("click", cam.global_position, Vector3.DOWN)
	_check(id != "" and drops.count() == before + 1, "a click in weapon mode lays a weapon out at once", "%s %d -> %d" % [id, before, drops.count()])
	if (spawns.get("_on_point") as Dictionary).is_empty():
		_report(CHECKS)
		return
	var taken := int((spawns.get("_on_point") as Dictionary).values()[0])
	drops.call("_remove", taken, 1)
	_check(drops.count() == before, "a taken weapon leaves its point empty")
	spawns.call("_physics_process", 5.0)
	_check(drops.count() == before, "it stays away until its respawn time")
	spawns.call("_physics_process", 20.0)
	_check(drops.count() == before + 1, "and is back after it")
	var theirs := drops.spawn({"id": &"rifle", "magazine": 1, "reserve": 0}, cam.global_position + Vector3(1, 0, 0), Vector3.ZERO, 1)
	var map_ids: Array = (spawns.get("_drop_point") as Dictionary).keys()
	_check(not map_ids.is_empty() and drops.is_pinned(int(map_ids[0])) and not drops.is_pinned(theirs), "a map weapon is pinned, a player's drop is not")
	spawns.refresh()
	_check(drops.has_drop(theirs), "a refresh leaves a player's drop where it lies")
	await _check_layer(game, cam.global_position)
	game.free()
	wb.free()
	_report(CHECKS)


## The server's map layer (gs-game's GSGameMapLayers), as the module opens it.
func _check_layer(game: FcGame, at: Vector3) -> void:
	var stack := game.player_stack
	var drops := game.weapon_drops
	var net := GSNetManager.new()
	net.is_server = true
	net.config_file = ""
	var _s := net.setup()
	add_child(net)
	FcMapLayer.attach(game, net)
	var layers: Node = net.get_meta(&"gs_map_layers")
	layers.set("dir", ROOT)
	layers.set("save_delay", -1.0)
	FcMapLayer.open(net, String(game.map.id))
	var doc: RefCounted = layers.get("layer")
	var held := drops.count()
	var _w: GSResult = doc.call("add", "weapons", {"pos": [at.x, at.y - 2.0, at.z + 2.0], "weapon": "rifle"}, "layer_gun")
	var _p: GSResult = doc.call("add", "spawns", {"pos": [at.x, at.y, at.z]}, "layer_spawn")
	await get_tree().process_frame
	_check(drops.count() == held + 1, "a layer weapon is laid out in the match", "%d -> %d" % [held, drops.count()])
	var has_site := func() -> bool: return stack.spawns.sites().any(func(s: GSSpawnSite) -> bool: return s.id == &"layer_spawn")
	_check(has_site.call(), "and a layer spawn is a site")
	FcMapLayer.open(net, "nowhere")
	await get_tree().process_frame
	_check(drops.count() == held and not has_site.call(), "another map's layer takes both away")
	net.free()

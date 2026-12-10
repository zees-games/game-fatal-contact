extends GSGameCheckSuite

## The in-game map editor in a running match: F9's mode over the workbench, a crosshair click that adds a spawn through the api, and the director's sites changing at once.
##
## [codeblock]
## godot --headless --path . res://examples/headless_map_edit.tscn
## [/codeblock]

const FcGame := preload("../game/fc_game.gd")
const FcMapEdit := preload("../game/fc_map_edit.gd")
const FcMap := preload("../maps/fc_map.gd")
const CHECKS := 9
const ROOT := "user://fc_map_edit_test"


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _run() -> void:
	print("arena: map edit")
	if not GSGameMapEditMode.available():
		print("gs-workbench is not linked: skipped")
		get_tree().quit(0)
		return
	var game := FcGame.new()
	game.tick_rate = 30
	game.headless = true
	game.register_service = false
	add_child(game)
	var ready := game.setup(FcMap.dm_atrium())
	_check(ready.ok, "the match sets up", str(ready.error))
	game.start(0)
	var stack := game.player_stack
	var set := stack.spawn_overrides
	set.roots = PackedStringArray([ROOT])
	var wb := GSGameWorkbench.new()
	wb.panel_mode = 1
	wb.accounts = false
	wb.config = {"panel": false}
	wb.listen_host_fn = func() -> bool: return true
	wb.add_set(set, "Spawn points (per map)")
	add_child(wb)
	_check(wb.start().ok and wb.api != null, "the workbench starts over the spawn set")
	(wb.api.get("runtime") as Object).set("save_root", ROOT)
	var cam := Camera3D.new()
	game.add_child(cam)
	var sites := stack.spawns.sites()
	var base := sites[0].position if not sites.is_empty() else Vector3.ZERO
	cam.global_position = base + Vector3(2.5, 3.0, 0.0)
	var mode := FcMapEdit.attach(self, wb, game, func() -> Camera3D: return cam)
	_check(mode != null, "the mode attaches")
	var before := stack.spawns.sites().size()
	_check(mode.toggle().ok and mode.is_active(), "F9 opens the editor")
	_check(FcMapEdit.shown(game).size() == before, "it shows every site of the match")
	var id: String = mode.editor.call("click", cam.global_position, Vector3.DOWN)
	_check(id != "", "a click at the crosshair places a point", id)
	var after := stack.spawns.sites().size()
	_check(after == before + 1, "and the director has it at once", "%d -> %d" % [before, after])
	var found := false
	for site: GSSpawnSite in stack.spawns.sites():
		found = found or String(site.id) == id
	_check(found, "under the id the editor gave it")
	_check(mode.toggle().ok and not mode.is_active(), "F9 closes it")
	game.free()
	wb.free()
	_report(CHECKS)

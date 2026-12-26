extends "res://addons/gs_game/tools/gs_game_map_edit_shot.gd"

## The map editor's Vehicles tab on the real client: a spot placed with a click, its player threshold and team edited,
## then removed with the Delete key. `godot --path . --script tools/vehicle_edit_shot.gd -- --scene=res://game/fc.tscn --map cp-orange-x3`


func _tabs() -> bool:
	var model := _mode.shell.model
	model.open_tab("vehicle_pads")
	await _settle(6)
	if model.active == null or model.active.id() != "vehicle_pads":
		printerr("vehicle_edit_shot: no vehicle tab (", model.active.id() if model.active != null else "none", ")")
		return false
	var before := model.total()
	# 0 on a map that ships spots means its world json is not where the game looks for it.
	var doc := str(model.active.world_doc_fn.call())
	print("vehicle_edit_shot: %d spots before, world doc '%s' (spots file %s)" % [before, doc, FileAccess.file_exists(doc.get_basename() + ".pads.json")])
	model.set_brush("humvee")
	await _click()
	await _settle(10)
	model.set_brush(model.brush)
	print("vehicle_edit_shot: placed %d -> %d, selected %s" % [before, model.total(), model.selection])
	if not await _shot("placed") or not await _cursor_shot("placed"):
		return false
	if model.selection.is_empty():
		return false
	var spot := str(model.selection[0])
	var edited: bool = model.active.set_property(spot, "min_players", 12.0) and model.active.set_property(spot, "team", "2")
	print("vehicle_edit_shot: edited %s, properties %s" % [edited, model.active.properties(spot).map(func(p: Dictionary) -> String: return "%s=%s" % [p["key"], p["value"]])])
	# The panel with the edited values, then the Delete key with the cursor out, where the shell takes it.
	_mode.shell.set_looking(false)
	await _settle(6)
	if not await _shot("edited"):
		return false
	_press(KEY_DELETE)
	await _settle(10)
	print("vehicle_edit_shot: after delete %d (was %d before placing)" % [model.total(), before])
	return await _shot("deleted")

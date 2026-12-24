extends Node

## Lifts the shade floor (maps/fc_light_floor.gd) into every built-in map's bake; a bake already
## lifted is left alone. tools/bake_lightmaps.sh runs it after the bake, or by hand:
## [code]godot --headless --path . res://tools/lightmap_floor.tscn[/code]

const FcMap := preload("../maps/fc_map.gd")
const FcLightFloor := preload("../maps/fc_light_floor.gd")


func _ready() -> void:
	var failed := 0

	for id: StringName in FcMap.ids():
		var map: FcMap = FcMap.by_id(id)
		var path := FcMap.BAKE_PATH % String(id)

		if map == null or map.is_imported() or not FileAccess.file_exists(path):
			continue

		var ambient := GSLightDocument.from_dictionary(map.lighting).ambient_colour
		var saved := FcLightFloor.apply(path, ambient)
		print("LIGHTMAP_FLOOR %s %s" % ["ok" if saved else "fail", id])
		failed += 0 if saved else 1

	get_tree().quit(1 if failed > 0 else 0)

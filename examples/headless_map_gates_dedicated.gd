extends "headless_hitreg_dedicated.gd"

## A dedicated server on a converted map with a real client ([code]map_gates.gd[/code]): the map's logic runs in the server's own process, and the
## client must see its spawn doors open for players, its gates stay shut through the setup phase and open when that ends.

const Gates := preload("map_gates.gd")
const FcMaps := preload("../maps/fc_map.gd")


func _suite() -> String:
	return "headless_map_gates_dedicated"


func _run() -> void:
	print("game-fatal-contact: a converted map's gates, server process and client (dedicated)")
	if FcMaps.imported_ids().has(StringName(Gates.map_id())):
		await Gates.play(self, BOTS)
	else:
		print("  note: %s is not linked here, nothing checked" % Gates.map_id())
	await _end()

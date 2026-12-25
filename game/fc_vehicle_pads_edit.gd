extends "res://addons/gs_game/runtime/gs_game_map_edit_vehicle_pads.gd"
## The editor's vehicle pads, starting from the ones the map's layer holds (a client's own file is not the server's). Loaded only when gs-game has the base script. No class_name.

const FcMapLayer := preload("fc_map_layer.gd")

## func() -> String: the running map's id.
var map_id_fn: Callable = Callable()


func attach(with: Dictionary) -> void:
	super.attach(with)
	var edited: Variant = FcMapLayer.pads(str(map_id_fn.call())) if map_id_fn.is_valid() else null
	if edited is Array:
		_pads = _clean(edited)
		_saved = JSON.stringify(_pads)

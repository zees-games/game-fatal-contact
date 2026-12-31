extends GSSimFcLockHud

## The Javelin's and Stinger's lock: held on an enemy vehicle long enough, the authority is told and the shot homes.
## The cone is gs-sim's (`GSSimSeeker.lock`, one call a physics tick while a launcher is in hand).

const FcGadgets := preload("fc_gadgets.gd")

## The client node, for its `game` and `bridge`.
var client: Node = null
var hud: Node = null

var game: Node:
	get: return client.game if client != null else null
var bridge: Node:
	get: return client.bridge if client != null else null

var _seeker: Object = null
var _locked := 0
var _progress := 0.0
var _told_at := 0


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_preset(PRESET_FULL_RECT)
	_seeker = ClassDB.instantiate(FcGadgets.CLASS) if ClassDB.class_exists(FcGadgets.CLASS) else null
	set_physics_process(_seeker != null)

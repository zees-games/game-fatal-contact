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


func _draw() -> void:
	if _progress <= 0.0:
		return
	var centre := size * 0.5
	var colour := Color(1.0, 0.25, 0.2) if _locked != 0 else Color(1.0, 0.85, 0.3)
	draw_arc(centre, 34.0, -PI * 0.5, -PI * 0.5 + TAU * _progress, 48, colour, 3.0, true)
	var font := get_theme_default_font()
	draw_string(font, centre + Vector2(-60.0, 58.0), "LOCKED" if _locked != 0 else "LOCKING", HORIZONTAL_ALIGNMENT_CENTER, 120.0, 16, colour)

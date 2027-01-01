extends RefCounted

## The phone's controls: gs-mobile's stick, drag-look and buttons over the HUD, driving the client's own
## [GSFpsTouchSampler]. Fire is read through [method is_held], so a thumb and auto-fire take the Fire key's path.
## Built on every client: a server may give auto-fire to keyboard players too (`sv_autofire_desktop`). See docs/client.md, "Touch".

const SelfScript := preload("fc_touch.gd")
const TagRules := preload("fc_name_tag_rules.gd")

## Offsets are from the bottom-right corner (see [GSTouchButtons]). Every radius is at least 24 so a
## button is 48 px across, thumb size, and the cluster still sits above the ammunition plate.
const LAYOUT: Array[Dictionary] = [
	{"id": &"fire", "label": "FIRE", "offset": Vector2(86, 150), "radius": 48.0},
	{"id": &"jump", "label": "JUMP", "offset": Vector2(195, 118), "radius": 38.0, "hold": GSFpsCommand.BUTTON_JUMP},
	{"id": &"crouch", "label": "DUCK", "offset": Vector2(60, 268), "radius": 34.0, "hold": GSFpsCommand.BUTTON_CROUCH},
	{"id": &"reload", "label": "R", "offset": Vector2(160, 252), "radius": 34.0},
	{"id": &"next", "label": "NEXT", "offset": Vector2(280, 185), "radius": 32.0},
]

## How far in from the right edge the cluster reaches, in design units, for HUD pieces that must clear it.
const CLUSTER_WIDTH := 370.0

var controls: GSMobileControls = null
## gs-ui's buttons inside the overlay, for the shell's DPI fit.
var buttons: GSTouchButtons:
	get:
		return controls.buttons if controls != null else null

var _client: Node = null


## Builds the overlay under [param host] (the HUD), following [param rules] (the server's). Never null.
static func build(client: Node, host: Control, sampler: GSFpsSampler, rules: GSMobileRules, menu_button: Button = null) -> RefCounted:
	var made: RefCounted = (SelfScript as GDScript).new()
	made.call(&"_setup", client, host, sampler, rules, menu_button)
	return made


func _setup(client: Node, host: Control, sampler: GSFpsSampler, rules: GSMobileRules, menu_button: Button) -> void:
	_client = client
	controls = GSMobileControls.new()
	controls.name = "TouchControls"
	controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if rules != null:
		controls.rules = rules
	if menu_button != null:
		controls.ignore_fn = GSSimStatic.of(&"GSSimMobileControls", &"menu_hit").bind(menu_button)
	controls.setup(sampler, LAYOUT)
	# Asked every frame, so gs-sim answers. A client's own `touch_live() -> bool` still decides whether they may act.
	controls.live_fn = GSSimStatic.of(&"GSSimFcTouch", &"live").bind(client)
	controls.crosshair_fn = GSSimStatic.of(&"GSSimFcTouch", &"crosshair").bind(client, TagRules)
	controls.targets_fn = GSSimStatic.of(&"GSSimFcTouch", &"targets").bind(client, TagRules)
	controls.eye_fn = GSSimStatic.of(&"GSSimFcTouch", &"eye").bind(client)
	controls.button_pressed.connect(_pressed)
	host.add_child(controls)


## A declared button held by a thumb, or Fire held by auto-fire.
func is_held(id: StringName) -> bool:
	return controls != null and controls.is_held(id)


## True when the overlay is up and forwards [param event] itself, or [param event] is the mouse Godot emulates
## from a touch, which would turn the view a second time.
func takes(event: InputEvent) -> bool:
	if controls == null or not controls.touch:
		return false
	return controls.takes(event) or (event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION)


func active() -> bool:
	return controls != null and controls.touch


func describe() -> Dictionary:
	return controls.describe() if controls != null else {"built": false}


func _pressed(id: StringName) -> void:
	if id == &"next":
		_client.call(&"touch_next_weapon")

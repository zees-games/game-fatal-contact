## The thermal sight's picture: while the local player is scoped with it, the world turns dim grey and every other
## living player white-hot. A look only: it shows nothing the screen did not (no seeing through walls or smoke).
extends GSSimFcThermal

const FcAttach := preload("fc_attach.gd")

## How often the lit bodies are looked at again while scoped, for the ones that came or changed.
const RELIGHT_SEC := 0.5
const SCREEN := """
shader_type canvas_item;
uniform sampler2D screen : hint_screen_texture, filter_nearest;
uniform vec3 glass;
varying vec2 at;
void vertex() {
	at = VERTEX;
}
void fragment() {
	if (distance(at, glass.xy) > glass.z) {
		discard;
	}
	float light = dot(texture(screen, SCREEN_UV).rgb, vec3(0.299, 0.587, 0.114));
	COLOR = vec4(vec3(light > 0.95 ? 1.0 : light * 0.45), 1.0);
}
"""
## The bodies' white, drawn only into the scope's lens picture (lens_size) when the scope has one, so nothing outside the glass changes.
const BODY := """
shader_type spatial;
render_mode unshaded;
uniform vec2 lens_size;
void fragment() {
	if (lens_size.x > 0.0 && distance(VIEWPORT_SIZE, lens_size) > 1.5) {
		discard;
	}
	ALBEDO = vec3(1.0);
}
"""

## The client node, for its `game` and whether it is scoped.
var client: Node = null
var hud: Node = null

var _on := false
var _lit: Array[GeometryInstance3D] = []
var _hot: ShaderMaterial = null
var _relight := Timer.new()
var _seen_def := -1
var _screen_shader := SCREEN
var _body_shader := BODY
var _thermal := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false
	_relight.wait_time = RELIGHT_SEC
	_relight.timeout.connect(_light)
	add_child(_relight)

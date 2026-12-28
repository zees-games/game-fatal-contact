## The thermal sight's picture: while the local player is scoped with it, the world turns dim grey and every other
## living player white-hot. A look only: it shows nothing the screen did not (no seeing through walls or smoke).
extends ColorRect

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
var _seen_code := -1
var _seen_id := &""
var _thermal := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false
	_relight.wait_time = RELIGHT_SEC
	_relight.timeout.connect(_light)
	add_child(_relight)


func _process(_delta: float) -> void:
	if _on:
		_fit_glass()
	var on := _wanted()
	if on != _on:
		_on = on
		visible = on
		if not on:
			_relight.stop()
			_cool()
			return
		if material == null:
			var shader := Shader.new()
			shader.code = SCREEN
			var screen := ShaderMaterial.new()
			screen.shader = shader
			material = screen
		_relight.start()
		_fit_glass()
		_light.call_deferred()


## Keeps the grey picture and the white bodies inside the sight's glass.
# hot-script: hud two uniforms while the one local thermal scope is up
func _fit_glass() -> void:
	var scope: Variant = hud.scope if hud != null and is_instance_valid(hud) else null
	var glass := Vector3(size.x * 0.5, size.y * 0.5, minf(size.x, size.y) * 0.3)
	var lens := Vector2.ZERO
	if scope != null and scope.has_method(&"glass_circle"):  # perf-lint: allow dynamic_call an older weapons pack has no circle
		glass = scope.call(&"glass_circle")  # perf-lint: allow dynamic_call an older weapons pack has no circle
		var picture: Texture2D = scope.call(&"lens_picture")  # perf-lint: allow dynamic_call same overlay
		lens = picture.get_size() if picture != null else Vector2.ZERO
	(material as ShaderMaterial).set_shader_parameter(&"glass", glass)
	if _hot != null:
		_hot.set_shader_parameter(&"lens_size", lens)


func _exit_tree() -> void:
	_cool()


func _wanted() -> bool:
	if client == null or client.game == null or hud == null or not client._scoped():
		return false
	var player: Object = hud.player
	if player == null or not is_instance_valid(player) or not player.is_alive() or player.arsenal == null:
		return false
	var slot: GSWeaponSlot = player.arsenal.current()
	if slot == null:
		return false
	var code := FcAttach.held_code(player.arsenal)
	if code != _seen_code or slot.def.id != _seen_id:
		_seen_code = code
		_seen_id = slot.def.id
		_thermal = _has_thermal(player.arsenal, code)
	return _thermal


func _has_thermal(arsenal: GSWeaponArsenal, code: int) -> bool:
	var base := arsenal.catalogue.get_def(arsenal.current().id())
	if code == 0 or base == null:
		return false
	var fitted := FcAttach.catalogue().apply(base, FcAttach.catalogue().decode(base, code))
	return fitted.ok and bool((fitted.value as GSWeaponDef).params.get(&"thermal", false))


func _light() -> void:
	if _hot == null:
		var shader := Shader.new()
		shader.code = BODY
		_hot = ShaderMaterial.new()
		_hot.shader = shader
	_cool()
	for other: Object in client.game.players():
		if other == hud.player or not other.is_alive() or other.body_mesh == null:
			continue
		for node: Node in other.body_mesh.find_children("*", "MeshInstance3D", true, false):
			var mesh := node as GeometryInstance3D
			if mesh.material_overlay == null:
				mesh.material_overlay = _hot
				_lit.append(mesh)


func _cool() -> void:
	for mesh in _lit:
		if is_instance_valid(mesh) and mesh.material_overlay == _hot:
			mesh.material_overlay = null
	_lit.clear()

## The thermal sight's picture: while the local player is scoped with it, the world turns dim grey and every other
## living player white-hot. A look only: it shows nothing the screen did not (no seeing through walls or smoke).
extends ColorRect

const FcAttach := preload("fc_attach.gd")

## The body's overlay, brighter than anything the screen shader lets through unchanged.
const HOT := Color(1.0, 1.0, 1.0)
## How often the lit bodies are looked at again while scoped, for the ones that came or changed.
const RELIGHT_SEC := 0.5
const SCREEN := """
shader_type canvas_item;
uniform sampler2D screen : hint_screen_texture, filter_nearest;
void fragment() {
	float light = dot(texture(screen, SCREEN_UV).rgb, vec3(0.299, 0.587, 0.114));
	COLOR = vec4(vec3(light > 0.95 ? 1.0 : light * 0.45), 1.0);
}
"""

## The client node, for its `game` and whether it is scoped.
var client: Node = null
var hud: Node = null

var _on := false
var _lit: Array[GeometryInstance3D] = []
var _hot: StandardMaterial3D = null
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
		_light.call_deferred()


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
		_hot = StandardMaterial3D.new()
		_hot.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_hot.albedo_color = HOT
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

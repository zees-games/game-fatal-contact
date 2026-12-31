## The radar: a plate in the HUD's colours, the map's buildings ([code]fc_hud_radar_map.gd[/code]), every dot as one
## MultiMesh ([code]fc_hud_radar_dots.gd[/code]) and you in the middle. Static parts redraw only when the settings or
## the theme change; a frame moves uniforms, two transforms and one buffer.
extends GSSimFcRadarNode

const Rules := preload("fc_radar_rules.gd")
const Dots := preload("fc_hud_radar_dots.gd")
const MapMesh := preload("fc_hud_radar_map.gd")
const TagRules := preload("fc_name_tag_rules.gd")
const FcPlayer := preload("fc_player.gd")
const Ink := preload("fc_hud_glance.gd").Ink

## Pixels a dot stops short of the edge.
const MARGIN := 10.0
const DOT_QUAD := 32.0
const CORNER := 14
## How solid the radar stays under a shell ballot.
const COVERED := 0.25
## The camera's height over the feet, for a viewer with no live body.
const EYE_HEIGHT := 1.6
## Seconds between reads of the players. Between them the dots only turn with the view.
const DOTS_PERIOD := 1.0 / 65.0

const DOT_SHADER := """
shader_type canvas_item;
uniform vec4 ink : source_color;
varying vec4 data;
varying vec4 tint;
void vertex() {
	data = INSTANCE_CUSTOM;
	tint = COLOR;
}
float triangle(vec2 p, vec2 a, vec2 b, vec2 c) {
	vec2 e0 = b - a, e1 = c - b, e2 = a - c;
	vec2 v0 = p - a, v1 = p - b, v2 = p - c;
	vec2 q0 = v0 - e0 * clamp(dot(v0, e0) / dot(e0, e0), 0.0, 1.0);
	vec2 q1 = v1 - e1 * clamp(dot(v1, e1) / dot(e1, e1), 0.0, 1.0);
	vec2 q2 = v2 - e2 * clamp(dot(v2, e2) / dot(e2, e2), 0.0, 1.0);
	float s = sign(e0.x * e2.y - e0.y * e2.x);
	vec2 d = min(min(vec2(dot(q0, q0), s * (v0.x * e0.y - v0.y * e0.x)),
		vec2(dot(q1, q1), s * (v1.x * e1.y - v1.y * e1.x))),
		vec2(dot(q2, q2), s * (v2.x * e2.y - v2.y * e2.x)));
	return -sqrt(d.x) * sign(d.y);
}
void fragment() {
	float heading = data.x, level = data.y, ping = data.z;
	float grow = data.w > 0.5 ? 0.75 : 1.0;
	vec2 p = (UV - 0.5) * 32.0 / grow;
	float d;
	if (level == 0.0) {
		vec2 ahead = vec2(sin(heading), -cos(heading));
		vec2 side = vec2(-ahead.y, ahead.x);
		d = min(length(p) - 4.5, triangle(p, ahead * 9.0, ahead * 3.0 + side * 3.6, ahead * 3.0 - side * 3.6));
	} else {
		// Another floor: a chevron pointing to it.
		vec2 q = vec2(p.x, level > 0.0 ? p.y : -p.y);
		d = triangle(q, vec2(0.0, -6.0), vec2(5.8, 4.5), vec2(-5.8, 4.5));
	}
	float body = clamp(0.5 - d, 0.0, 1.0);
	float rim = clamp(2.0 - d, 0.0, 1.0);
	vec3 colour = mix(ink.rgb, tint.rgb, body);
	float alpha = rim * tint.a;
	if (ping >= 0.0) {
		float ring = clamp(1.4 - abs(length(p) - (5.0 + ping * 10.0)), 0.0, 1.0) * (1.0 - ping);
		colour = mix(colour, tint.rgb, ring * (1.0 - rim));
		alpha = max(alpha, ring * tint.a);
	}
	COLOR = vec4(colour, alpha);
}
"""

var dots := Dots.new()
var shape: StringName = &"circle"
var corner: StringName = &"top_right"
var offset := Vector2.ZERO
var height := 200.0
var zoom := 1.0
var opacity := 1.0
var rotate_map := true
var wanted := true

var _map := MapMesh.new()
var _rings := Control.new()
var _dots := MultiMeshInstance2D.new()
var _arrow := Node2D.new()
var _north := Node2D.new()
var _silent := PackedStringArray()
var _enemy_colour := Color.WHITE
var _view := PackedFloat64Array()
var _covered := false
var _dots_due := 0.0
## What is up in the dots' buffer.
var _dots_up := 0.0


func _init() -> void:
	name = "Radar"
	_enemy_colour = TagRules.enemy_colour.lightened(0.25)
	visible = false
	_view.resize(Dots.View.COUNT)
	_silent = _silent_weapons()
	add_child(_map)
	_rings.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rings.draw.connect(_draw_rings)
	add_child(_rings)
	_north.draw.connect(_draw_north)
	add_child(_north)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_2D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = _make_quad()
	_dots.multimesh = multimesh
	var shader := Shader.new()
	shader.code = DOT_SHADER
	var dot_material := ShaderMaterial.new()
	dot_material.shader = shader
	_dots.material = dot_material
	add_child(_dots)
	_arrow.draw.connect(_draw_arrow)
	add_child(_arrow)


## Reads the player's `radar*` settings. True when the radar's place or size changed, so the HUD makes room again.
func configure(settings: Object) -> bool:
	_enemy_colour = TagRules.enemy_colour.lightened(0.25)
	var before := [wanted, shape, corner, offset, height]
	wanted = settings.get_bool(&"radar", true)
	shape = StringName(str(settings.get_string(&"radar_shape", "circle")))
	corner = StringName(str(settings.get_string(&"radar_position", "top_right")))
	offset = Vector2(float(settings.get_float(&"radar_offset_x", 0.0)), float(settings.get_float(&"radar_offset_y", 0.0)))
	height = clampf(float(settings.get_float(&"radar_size", 200.0)), 120.0, 360.0)
	zoom = clampf(float(settings.get_float(&"radar_zoom", 1.0)), 1.0, 3.0)
	opacity = clampf(float(settings.get_float(&"radar_opacity", 1.0)), 0.2, 1.0)
	var turns: bool = settings.get_bool(&"radar_rotate", true)
	if turns != rotate_map:
		rotate_map = turns
		_rings.queue_redraw()
	modulate.a = opacity * (COVERED if _covered else 1.0)
	return before != [wanted, shape, corner, offset, height]


func footprint() -> Rect2:
	return Rect2(Vector2.ZERO, size)


## Dims under [param cover], the shell's ballots in the HUD's coordinates.
func dim_under(cover: Rect2) -> void:
	var covered := cover.has_area() and cover.intersects(Rect2(position, size))
	if covered != _covered:
		_covered = covered
		modulate.a = opacity * (COVERED if covered else 1.0)


func _notification(what: int) -> void:
	if (what == NOTIFICATION_RESIZED or what == NOTIFICATION_THEME_CHANGED) and is_inside_tree():
		restyle()


func _ready() -> void:
	restyle()


func _ink(key: StringName) -> Color:
	return Ink.c(self, key)



static func _make_quad() -> ArrayMesh:
	var h := DOT_QUAD * 0.5
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector2Array([Vector2(-h, -h), Vector2(h, -h), Vector2(h, h), Vector2(-h, h)])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Blades and grenades: using one gives nobody away.
static func _silent_weapons() -> PackedStringArray:
	var out := PackedStringArray()
	var catalogue := FcPlayer.weapon_catalogue()
	for id: StringName in catalogue.ids():
		var def := catalogue.get_def(id)
		if def != null and (def.slot == AwWeaponIds.SLOT_MELEE or def.slot == AwWeaponIds.thrown_slot()):
			out.push_back(String(id))
	return out

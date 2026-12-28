## The buildings under the radar's dots: one mesh of every solid's footprint, built once a map and turned by a shader,
## so a frame costs a few uniforms. gs-sim's [code]GSSimRadar.map_mesh[/code] builds it.
extends Node2D

const CLASS := &"GSSimRadar"
const API := 1

const SHADER := """
shader_type canvas_item;
uniform vec2 eye;
uniform float yaw;
uniform float ppm;
uniform float feet;
uniform vec2 half_size;
uniform bool circle;
uniform bool lines;
uniform vec4 wall_colour : source_color;
uniform vec4 floor_colour : source_color;
uniform vec4 line_colour : source_color;
varying vec2 at;
varying vec4 tint;
void vertex() {
	vec2 d = VERTEX - eye;
	float c = cos(yaw);
	float s = sin(yaw);
	at = vec2(d.x * c - d.y * s, d.x * s + d.y * c) * ppm;
	VERTEX = at + half_size;
	tint = COLOR;
}
void fragment() {
	vec2 edge = half_size - vec2(2.0);
	if (circle ? length(at) > edge.x : any(greaterThan(abs(at), edge))) discard;
	// Over the head is a ceiling or a floor above, which would cover everything.
	if (UV.x > feet + 2.2) discard;
	bool wall = UV.y > feet + 0.9;
	vec4 colour = lines ? line_colour : (wall ? wall_colour : floor_colour);
	if (lines && !wall) colour.a *= 0.3;
	// Far below fades, so a drop reads as a drop.
	colour.a *= 1.0 - 0.6 * smoothstep(3.0, 9.0, feet - UV.y);
	COLOR = vec4(colour.rgb, colour.a * tint.a);
}
"""

var _fill := MeshInstance2D.new()
var _lines := MeshInstance2D.new()
var _native: Object = null
var _built_map: Object = null
var _built_root: Object = null


func _init() -> void:
	var shader := Shader.new()
	shader.code = SHADER
	for part: MeshInstance2D in [_fill, _lines]:
		var material_of := ShaderMaterial.new()
		material_of.shader = shader
		material_of.set_shader_parameter(&"lines", part == _lines)
		part.material = material_of
		add_child(part)
	if ClassDB.class_exists(CLASS) and ClassDB.class_get_integer_constant(CLASS, &"API") == API:
		_native = ClassDB.instantiate(CLASS)


## Whether [param map] is not the one built: the caller forgets the last map's shots then.
func sync(map: Object) -> bool:
	var root: Object = map.get(&"collision_root") if map != null else null  # perf-lint: allow dynamic_call only an imported map has it
	if map == _built_map and root == _built_root:
		return false
	_built_map = map
	_built_root = root
	_fill.mesh = null
	_lines.mesh = null
	if map != null and _native != null:
		_build(map, root as Node)
	return true


## The mesh is drawn where the shader puts it, so the canvas is told the radar's rect or it culls by world metres.
func set_rect(rect: Rect2) -> void:
	for part: MeshInstance2D in [_fill, _lines]:
		RenderingServer.canvas_item_set_custom_rect(part.get_canvas_item(), true, rect)


func set_uniform(key: StringName, value: Variant) -> void:
	(_fill.material as ShaderMaterial).set_shader_parameter(key, value)
	(_lines.material as ShaderMaterial).set_shader_parameter(key, value)


func _build(map: Object, root: Node) -> void:
	# A built-in map is its boxes; an imported one is its brushes.
	var imported: bool = map.call(&"is_imported")
	var boxes := PackedVector3Array()
	if not imported:
		for box: AABB in map.get(&"boxes"):
			boxes.push_back(box.position)
			boxes.push_back(box.size)
	if not imported or (root != null and not root.is_inside_tree()):
		root = null
	var made: Array[Variant] = _native.call(&"map_mesh", root, boxes)
	_show(made[0], made[1], made[2], made[3])


func _show(vertices: PackedVector2Array, heights: PackedVector2Array, fill: PackedInt32Array, lines: PackedInt32Array) -> void:
	_fill.mesh = _surface(vertices, heights, fill, Mesh.PRIMITIVE_TRIANGLES)
	_lines.mesh = _surface(vertices, heights, lines, Mesh.PRIMITIVE_LINES)


static func _surface(vertices: PackedVector2Array, heights: PackedVector2Array, indices: PackedInt32Array, kind: Mesh.PrimitiveType) -> ArrayMesh:
	if indices.is_empty():
		return null
	var arrays := []  # perf-lint: allow alloc once a map build
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = heights
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(kind, arrays)
	return mesh

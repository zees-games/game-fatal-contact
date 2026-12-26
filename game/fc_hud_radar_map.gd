## The buildings under the radar's dots: one mesh of every solid's footprint, built once a map and turned by a shader,
## so a frame costs a few uniforms. gs-sim's [code]GSSimRadar.map_mesh[/code] builds it; [method _add] and
## [method _mesh] are its specification and build the same without the library, a slice a frame.
extends Node2D

const CLASS := &"GSSimRadar"
const API := 1
const SLAB := 300.0
const SPECK := 0.05
## Microseconds a frame the script build may take.
const SLICE_USEC := 2000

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
## The script build's solids still to add, as point lists, and the pieces added.
var _todo: Array[PackedVector3Array] = []
var _next := 0
var _pieces: Array[Array] = []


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
		if not _todo.is_empty():
			_step()
		return false
	_built_map = map
	_built_root = root
	_fill.mesh = null
	_lines.mesh = null
	_todo.clear()
	_next = 0
	_pieces.clear()
	if map != null:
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
	if _native != null:
		var made: Array[Variant] = _native.call(&"map_mesh", root, boxes)
		_show(made[0], made[1], made[2], made[3])
		return
	for i in range(0, boxes.size(), 2):
		var corners := PackedVector3Array()
		for c in 8:
			corners.push_back(boxes[i] + boxes[i + 1] * Vector3(c & 1, (c >> 1) & 1, (c >> 2) & 1))
		_todo.append(corners)
	if root != null:
		_walk(root)


func _walk(node: Node) -> void:
	var shape := node as CollisionShape3D
	if shape != null and not shape.disabled:
		var at := shape.global_transform
		if shape.shape is ConvexPolygonShape3D:
			_todo.append(at * (shape.shape as ConvexPolygonShape3D).points)
		elif shape.shape is ConcavePolygonShape3D:
			var faces := at * (shape.shape as ConcavePolygonShape3D).get_faces()
			for i in range(0, faces.size() - 2, 3):
				_todo.append(faces.slice(i, i + 3))
	for child in node.get_children():
		_walk(child)


func _step() -> void:
	var until := Time.get_ticks_usec() + SLICE_USEC
	# In order: it breaks height ties, as the native build does.
	while _next < _todo.size() and Time.get_ticks_usec() < until:
		_add(_todo[_next])
		_next += 1
	if _next >= _todo.size():
		_todo.clear()
		_next = 0
		_mesh()


# native-twin: GSSimRadar.map_mesh
func _add(points: PackedVector3Array) -> void:
	var low := INF
	var high := -INF
	var flat := PackedVector2Array()
	for p in points:
		low = minf(low, p.y)
		high = maxf(high, p.y)
		flat.push_back(Vector2(p.x, p.z))
	var ring := _hull(flat)
	if ring.size() < 3 or _area(ring) < SPECK:
		return
	var box := Rect2(ring[0], Vector2.ZERO)
	for p in ring:
		box = box.expand(p)
	if box.size.x > SLAB and box.size.y > SLAB:
		return
	_pieces.append([high, _pieces.size(), low, ring])  # perf-lint: allow alloc once a solid, a map build


func _mesh() -> void:
	# By height, so a wall draws over its floor.
	_pieces.sort()
	var vertices := PackedVector2Array()
	var heights := PackedVector2Array()
	var fill := PackedInt32Array()
	var lines := PackedInt32Array()
	for piece: Array in _pieces:
		var base := vertices.size()
		var ring: PackedVector2Array = piece[3]
		var n := ring.size()
		for p in ring:
			vertices.push_back(p)
			heights.push_back(Vector2(piece[2], piece[0]))
		for i in range(1, n - 1):
			fill.append_array([base, base + i, base + i + 1])  # perf-lint: allow alloc once a map build
		for i in n:
			lines.append_array([base + i, base + (i + 1) % n])  # perf-lint: allow alloc once a map build
	_pieces.clear()
	_show(vertices, heights, fill, lines)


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


## The convex hull, without the repeated first point (monotone chain).
static func _hull(points: PackedVector2Array) -> PackedVector2Array:
	points.sort()
	var unique := PackedVector2Array()
	for p in points:
		if unique.is_empty() or unique[unique.size() - 1] != p:
			unique.push_back(p)
	if unique.size() < 3:
		return unique
	var out := PackedVector2Array()
	var lower := 2
	for pass_of in 2:
		for k in range(0 if pass_of == 0 else 1, unique.size()):
			var p := unique[k] if pass_of == 0 else unique[unique.size() - 1 - k]
			while out.size() >= lower and (out[out.size() - 1] - out[out.size() - 2]).cross(p - out[out.size() - 2]) <= 0.0:
				out.remove_at(out.size() - 1)
			out.push_back(p)
		lower = out.size() + 1
	out.remove_at(out.size() - 1)
	return out


static func _area(ring: PackedVector2Array) -> float:
	var sum := 0.0
	for i in range(1, ring.size() - 1):
		sum += (ring[i] - ring[0]).cross(ring[i + 1] - ring[0])
	return absf(sum) * 0.5

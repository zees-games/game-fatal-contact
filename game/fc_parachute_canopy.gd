extends MeshInstance3D
## One ram-air parachute: nine cells, ribs, suspension lines, risers and shoulder straps, built once and shared.
## The origin is the wearer's feet, facing -Z. All motion (opening, flutter, landing in a heap) is in the vertex shader,
## so a canopy costs no script per frame. Drawing only: it has no collision.

const CELLS := 9
const SPAN_STEPS := 6
const CHORD_STEPS := 10
const ARC_RADIUS := 5.0
const HALF_ARC := 0.66
const CANOPY_Y := 5.4
const CHORD := 2.3
const SHOULDER := Vector3(0.21, 1.45, 0.04)
const RISER_TOP := Vector3(0.34, 2.45, 0.0)
const LINE_WIDTH := 0.012
const STRAP_WIDTH := 0.05

const MAIN := Color(0.95, 0.36, 0.06)
const ALT := Color(0.93, 0.93, 0.9)
const EDGE := Color(0.09, 0.1, 0.13)
const LINE := Color(0.16, 0.16, 0.18)

const SHADER := """
shader_type spatial;
render_mode cull_disabled, shadows_disabled, diffuse_burley, specular_schlick_ggx;

uniform float inflate = 1.0;
uniform float slump = 0.0;
uniform float fade = 1.0;

void vertex() {
	vec3 p = VERTEX;
	float height = clamp(p.y / 5.4, 0.0, 1.0);
	float open = clamp(inflate, 0.0, 1.0);
	p.x *= mix(0.14, 1.0, open);
	p.z *= mix(0.45, 1.0, open);
	p.y = mix(1.4 + (p.y - 1.4) * 0.72, p.y, open);
	float high = smoothstep(2.5, 5.0, p.y);
	p.y += high * (0.022 * sin(TIME * 7.0 + p.x * 3.0 + p.z * 4.0) + (1.0 - open) * 0.28 * sin(p.x * 11.0 + TIME * 24.0));
	float flat_y = 0.03 + height * 0.16 * abs(sin(p.x * 3.1 + p.z * 2.3)) + height * 0.05 * sin(p.x * 9.0 - p.z * 7.0);
	p.y = mix(p.y, flat_y, slump);
	p.z += slump * height * (2.4 + 0.45 * sin(p.x * 2.2));
	p.x *= 1.0 + slump * 0.12 * sin(p.z * 3.7);
	VERTEX = p;
}

void fragment() {
	if (fade < 0.999) {
		float grain = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
		if (fade <= grain) {
			discard;
		}
	}
	// Ripstop weave, then light coming through the cloth from the sky.
	vec2 weave = abs(fract(UV * vec2(48.0, 32.0)) - 0.5);
	float thread = smoothstep(0.42, 0.5, max(weave.x, weave.y)) * COLOR.a;
	// The colours are authored in sRGB.
	ALBEDO = pow(COLOR.rgb, vec3(2.2)) * (1.0 - 0.12 * thread);
	ROUGHNESS = 0.62;
	SPECULAR = 0.35;
	EMISSION = ALBEDO * 0.07 * COLOR.a;
}
"""

static var _shared_mesh: ArrayMesh = null
static var _shared_shader: Shader = null


func _init() -> void:
	if _shared_mesh == null:
		_shared_shader = Shader.new()
		_shared_shader.code = SHADER
		_shared_mesh = _build()
	mesh = _shared_mesh
	var mat := ShaderMaterial.new()
	mat.shader = _shared_shader
	material_override = mat
	custom_aabb = AABB(Vector3(-4.5, -0.5, -2.0), Vector3(9.0, 7.5, 7.0))


func set_amount(uniform: StringName, value: float) -> void:
	(material_override as ShaderMaterial).set_shader_parameter(uniform, value)


## A point of the canopy: [param u] across the span (-1..1), [param v] from nose (0) to tail (1), [param lift] off the
## bottom skin as a share of the section's thickness.
static func _point(u: float, v: float, lift: float) -> Vector3:
	var angle := u * HALF_ARC
	var cell := fposmod((u + 1.0) * 0.5 * CELLS, 1.0)
	# Each cell balloons between its ribs.
	var bulge := sin(PI * cell) * 0.09
	var taper := 1.0 - 0.22 * u * u
	var section := 0.34 * sqrt(clampf(v * 1.15 + 0.02, 0.0, 1.0)) * (1.0 - v) * 1.55 * taper
	var y := section * lift + (bulge * lift if lift > 0.0 else 0.0) * (1.0 - v)
	var out := Vector3(sin(angle), cos(angle), 0.0)
	var on_arc := Vector3(ARC_RADIUS * sin(angle), CANOPY_Y - ARC_RADIUS * (1.0 - cos(angle)), 0.0)
	return on_arc + out * y + Vector3(0.0, 0.0, (v - 0.42) * CHORD * taper)


static func _vertex(st: SurfaceTool, p: Vector3, colour: Color, uv: Vector2) -> void:
	st.set_color(colour)
	st.set_uv(uv)
	st.add_vertex(p)


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, colour: Color,
		uv_a := Vector2.ZERO, uv_c := Vector2.ZERO) -> void:
	var uv_b := Vector2(uv_c.x, uv_a.y)
	var uv_d := Vector2(uv_a.x, uv_c.y)
	_vertex(st, a, colour, uv_a)
	_vertex(st, b, colour, uv_b)
	_vertex(st, c, colour, uv_c)
	_vertex(st, a, colour, uv_a)
	_vertex(st, c, colour, uv_c)
	_vertex(st, d, colour, uv_d)


## A cord from [param a] to [param b] as two crossed ribbons, cut up so the shader can bend it.
static func _cord(st: SurfaceTool, a: Vector3, b: Vector3, width: float, colour: Color, pieces := 6) -> void:
	var along := (b - a).normalized()
	var side := along.cross(Vector3.FORWARD if absf(along.z) < 0.9 else Vector3.RIGHT).normalized() * width * 0.5
	var other := along.cross(side).normalized() * width * 0.5
	for i in pieces:
		var p := a.lerp(b, float(i) / pieces)
		var q := a.lerp(b, float(i + 1) / pieces)
		_quad(st, p - side, p + side, q + side, q - side, colour)
		_quad(st, p - other, p + other, q + other, q - other, colour)


static func _build() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var steps := CELLS * SPAN_STEPS
	for i in steps:
		var u0 := -1.0 + 2.0 * i / steps
		var u1 := -1.0 + 2.0 * (i + 1) / steps
		@warning_ignore("integer_division")
		var cell := i / SPAN_STEPS
		var colour := MAIN if cell % 2 == 0 else ALT
		for j in CHORD_STEPS:
			# Denser toward the nose, where the section curves.
			var v0 := pow(float(j) / CHORD_STEPS, 1.3)
			var v1 := pow(float(j + 1) / CHORD_STEPS, 1.3)
			var trim := EDGE if j == CHORD_STEPS - 1 else colour
			_quad(st, _point(u0, v0, 1.0), _point(u1, v0, 1.0), _point(u1, v1, 1.0), _point(u0, v1, 1.0), trim,
					Vector2(u0 * 4.0, v0 * 3.0), Vector2(u1 * 4.0, v1 * 3.0))
			_quad(st, _point(u0, v0, 0.0), _point(u1, v0, 0.0), _point(u1, v1, 0.0), _point(u0, v1, 0.0),
					trim.darkened(0.18), Vector2(u0 * 4.0, v0 * 3.0), Vector2(u1 * 4.0, v1 * 3.0))
		# The open nose: a shadowed mouth set just inside the leading edge.
		_quad(st, _point(u0, 0.0, 0.0), _point(u1, 0.0, 0.0), _point(u1, 0.05, 1.0), _point(u0, 0.05, 1.0), EDGE)
	for rib in CELLS + 1:
		var u := -1.0 + 2.0 * rib / CELLS
		for j in CHORD_STEPS:
			var v0 := pow(float(j) / CHORD_STEPS, 1.3)
			var v1 := pow(float(j + 1) / CHORD_STEPS, 1.3)
			_quad(st, _point(u, v0, 0.0), _point(u, v1, 0.0), _point(u, v1, 1.0), _point(u, v0, 1.0), EDGE)
	for side: float in [-1.0, 1.0]:
		var shoulder := Vector3(SHOULDER.x * side, SHOULDER.y, SHOULDER.z)
		var riser := Vector3(RISER_TOP.x * side, RISER_TOP.y, RISER_TOP.z)
		# Harness: the strap down the chest to the belt, and the riser up from the shoulder.
		_cord(st, shoulder, Vector3(0.1 * side, 1.0, -0.14), STRAP_WIDTH, EDGE, 3)
		_cord(st, shoulder, riser, STRAP_WIDTH, EDGE, 4)
		for rib: int in [1, 2, 3, 4]:
			var u := side * (float(rib) * 2.0 / CELLS + 1.0 / CELLS - 0.11)
			for v: float in [0.08, 0.5, 0.9]:
				_cord(st, riser, _point(u, v, 0.0), LINE_WIDTH, LINE)
	_cord(st, Vector3(-0.1, 1.0, -0.14), Vector3(0.1, 1.0, -0.14), STRAP_WIDTH, EDGE, 2)
	st.index()
	st.generate_normals()
	return st.commit()

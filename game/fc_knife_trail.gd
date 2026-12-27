extends Node3D
## A thrown knife's streak: a fading ribbon behind it while it flies, so a spinning knife (a Boomerang above all) reads from across the map instead of as a dark sliver. Put under the knife's model; it draws in world space, follows its parent and empties itself once the knife stops (lying or stuck). Presentation only.
## Three things make a flying knife readable from the overview or a third-person camera: the streak is never thinner on screen than [member min_angle] (it widens with the camera's distance), a small glint rides the knife at a fixed screen size, and the model itself is drawn [member flight_scale] times larger while it flies.

## How long a point of the streak lasts (seconds) and how wide it starts (metres).
@export var life: float = 0.35
@export var width: float = 0.2
## The narrowest the streak's head is drawn, as an angle seen from the camera (radians): at 30 m, 0.015 is 0.45 m wide.
## 0 draws it at [member width] at any distance.
@export var min_angle: float = 0.015
## Below this speed (m/s) no new points are laid, so a knife lying, stuck or riding a running body lets its streak fade out.
@export var min_speed: float = 10.0
@export var color: Color = Color(1.0, 0.93, 0.7, 0.95)
## The glint riding a flying knife: its size as a share of the screen's height (0 draws none) and its colour.
@export var glint_size: float = 0.06
@export var glint_color: Color = Color(1.0, 0.97, 0.85, 1.0)
## The knife model's scale while it flies, eased back to 1 as it slows (1 leaves the model alone).
@export var flight_scale: float = 1.6
## Near the camera the flight look is wrong: a knife leaves the thrower's eye (the knives layer throws from the camera), so its first frames drew the model, enlarged by [member flight_scale], filling the screen, and the streak as a pale band across it.
## Closer than [member near_hide] metres the model and streak are not drawn (the view model shows the throw); out to [member near_full] the enlargement grows in with the distance.
@export var near_hide: float = 0.9
@export var near_full: float = 3.0
## Only for this long after the knife appears (seconds): a knife lying or stuck near the camera later is drawn as it is.
@export var near_window: float = 0.5

## The streak in GameSpice Sim: it owns the points, the clock, the near fade and the ribbon, and moves the glint and the model.
## The look is handed over once, as the streak is built.
const _Loops := preload("fc_side_loops.gd")
var _native: Object = null
var _mesh: ImmediateMesh = null
var _drawn: MeshInstance3D = null
var _material: StandardMaterial3D = null
var _glint: MeshInstance3D = null

const _Cvars := preload("fc_hitch_cvars.gd")
## cl_trail_share: the streak material and glint quad every knife draws, made once (a knife's first flight compiled them: Streak and Glint, 113 ms).
static var _shared_streak: StandardMaterial3D = null
## Keyed by an AABB holding the tint (position r, g, b; size x a) and the size (size y): a value key, so a lookup builds no string.
static var _shared_glints: Dictionary[AABB, QuadMesh] = {}


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY


## Built on the first frame, not in [method _ready]: the knives layer measures the model's mesh extent as it is made,
## and an empty ribbon there would stretch that box to the world origin.
func _build() -> void:
	_mesh = ImmediateMesh.new()
	_drawn = MeshInstance3D.new()
	_drawn.name = "Streak"
	_drawn.mesh = _mesh
	_drawn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_drawn.extra_cull_margin = 16384.0
	_material = _streak_material()
	add_child(_drawn)
	if glint_size > 0.0:
		_glint = _make_glint()
		add_child(_glint)
	_native = _Loops.make_native(&"GSSimKnifeTrail", &"fly")
	if _native != null:
		_native.attach(_mesh, _material)
		_native.set_style(life, width, min_angle, min_speed, color)
		_native.set_near(near_hide, near_full, near_window)


## The streak's material: shared with cl_trail_share on, a new one per knife off.
static func _streak_material() -> StandardMaterial3D:
	if _Cvars.trail_share and _shared_streak != null:
		return _shared_streak
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# Mixed, not added: an added streak vanishes over the pale floors and skies most maps have.
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = true
	material.no_depth_test = false
	# A bright core with a dark rim, so it reads over pale floors and dark walls alike.
	var across := Gradient.new()
	across.offsets = PackedFloat32Array([0.0, 0.18, 0.38, 0.5, 0.62, 0.82, 1.0])
	var rim := Color(0.12, 0.1, 0.08, 0.7)
	across.colors = PackedColorArray([Color(rim, 0.0), rim, Color.WHITE, Color.WHITE, Color.WHITE, rim, Color(rim, 0.0)])
	var soft := GradientTexture2D.new()
	soft.gradient = across
	soft.width = 64
	soft.height = 1
	material.albedo_texture = soft
	if _Cvars.trail_share:
		_shared_streak = material
	return material


## The glint's quad (its material on it) for [param size] and [param tint]: shared per size and tint with cl_trail_share on.
static func _glint_mesh(size: float, tint: Color) -> QuadMesh:
	var key := AABB(Vector3(tint.r, tint.g, tint.b), Vector3(tint.a, size, 0.0))
	if _Cvars.trail_share and _shared_glints.has(key):
		return _shared_glints[key]
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var spot := Gradient.new()
	spot.offsets = PackedFloat32Array([0.0, 0.25, 0.55, 1.0])
	spot.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.9), Color(1, 1, 1, 0.3), Color(1, 1, 1, 0)])
	var tex := GradientTexture2D.new()
	tex.gradient = spot
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 32
	tex.height = 32
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.fixed_size = true
	mat.albedo_texture = tex
	mat.albedo_color = tint
	quad.material = mat
	if _Cvars.trail_share:
		_shared_glints[key] = quad
	return quad


## What a flying knife draws, for a load cover's [GSRenderWarmup] (cl_trail_share; empty off): a short streak strip in the streak's own
## vertex format (colour and UV) and the default glint's quad.
static func warm_items() -> Array:  # perf-lint: allow untyped_array the load cover's list holds meshes and materials
	if not _Cvars.trail_share:
		return []
	var material := _streak_material()
	var strip := ImmediateMesh.new()
	strip.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, material)
	for i in 4:
		strip.surface_set_color(Color(1, 1, 1, 0.5))
		strip.surface_set_uv(Vector2(float(i % 2), 0.0))
		strip.surface_add_vertex(Vector3(float(i % 2) * 0.1, float(i >> 1) * 0.1, 0.0))
	strip.surface_end()
	return [strip, material, _glint_mesh(0.06, Color(1.0, 0.97, 0.85, 1.0))]


## A round soft spot, billboarded at a fixed screen size, so the knife is a point of light however far away it is.
func _make_glint() -> MeshInstance3D:
	var quad := _glint_mesh(glint_size, glint_color)
	var glint := MeshInstance3D.new()
	glint.name = "Glint"
	glint.mesh = quad
	glint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glint.visible = false
	return glint


# native-twin: GSSimKnifeTrail.fly
func _process(delta: float) -> void:
	if _drawn == null:
		_build()
	if _native != null:
		_native.fly(self, _glint, delta, flight_scale)

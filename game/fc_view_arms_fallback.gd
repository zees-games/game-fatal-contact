extends RefCounted

## Arms never disappear (fc_view_arms.gd). Where the arms cannot be drawn, because the body model is missing (gs-player-char falls back to a skinless capsule) or its meshes did not load, they are rebuilt as the stock person (TMC's default arms), and if that cannot be drawn either the view model's own hands come back.
## It also covers the Compatibility renderer (every browser): it has no per-instance shader uniforms, so GSViewArmsMaterial's `instance uniform draw_depth` does not compile and the arms drew as nothing at all while the view model's hands were off.
## There the arms' material is swapped for a copy with plain uniforms, set each frame.

## Set from a test to take the plain-material path without the Compatibility renderer.
static var force_plain_material := false
## Frames the arms may stay undrawable before the next step of the fallback.
const AFTER_FRAMES := 20
const STOCK := 1
const VIEW_MODEL := 2
## GSSimViewArmsGuard.guard's answers that ask for work here: the next step of the fallback, the plain copies.
const REBUILD := 2
const COPY := 3

var state := 0
## Watches whether the arms draw, and holds the plain copies ([method plain_materials]) at the frame's depth.
var _arms_guard: Object = make_guard()
static var _asker: Object = null
## Called with the rig and the stock look before the stock rebuild, to tune and dress it as the first build was
## ([code]fc_view_arms.gd[/code] sets it). Rebuilt bare, a respawn whose arms were slow to draw kept the stock kit's short
## sleeves, pink skin to the elbow, for the rest of the match (FC footage: "bare pink sleeveless hands on respawn").
var prepare := Callable()


static func needs_plain_material() -> bool:
	return force_plain_material or RenderingServer.get_current_rendering_method() == "gl_compatibility"


## The arms' figure (gs-player-char adds it as the child "Arms"); null when it is not built.
static func figure(arms: Node) -> GSHumanoidFigure:
	return arms.get_node_or_null(^"Arms") as GSHumanoidFigure if arms != null else null


## Whether [param fig] has something to draw: a skinned body with a mesh, not the capsule a missing body falls back to.
# native-twin: GSSimViewArmsGuard.drawable
static func drawable(fig: GSHumanoidFigure) -> bool:
	if _asker == null:
		_asker = make_guard()
	return _asker != null and _asker.drawable(fig)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


static func make_guard() -> Object:
	return ClassDB.instantiate(&"GSSimViewArmsGuard") if ClassDB.class_exists(&"GSSimViewArmsGuard") else null


## Called every frame by the arms. True while the arms are theirs to draw.
# native-twin: GSSimViewArmsGuard.guard
func tick(arms: GSPlayerViewArms, model: AwViewModel, camera: Camera3D, depth: float) -> bool:
	if state == VIEW_MODEL or _arms_guard == null:
		return state != VIEW_MODEL
	var eye := camera.global_position if camera != null else Vector3.ZERO
	match int(_arms_guard.guard(arms, figure(arms), AFTER_FRAMES, needs_plain_material(), depth, eye)):  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
		REBUILD:
			_step(arms, model)
		COPY:
			_arms_guard.set_plain(plain_materials(arms), depth, eye)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	return state != VIEW_MODEL


func _step(arms: GSPlayerViewArms, model: AwViewModel) -> void:
	if state == 0:
		state = STOCK
		GSLog.warn(&"fc.view_arms", "arms undrawable; rebuilding as the stock person")
		var stock := GSHumanoidLook.stock(0)
		if prepare.is_valid():
			prepare.call(arms, stock)  # perf-lint: allow dynamic_call once per match, on the stock rebuild only
		arms.build(stock, 1.8)
		_arms_guard.reset()  # perf-lint: allow dynamic_call once per match, on the stock rebuild only
		return
	state = VIEW_MODEL
	GSLog.warn(&"fc.view_arms", "stock arms undrawable too; the view model draws its own hands")
	arms.visible = false
	if model != null:
		model.show_arms = true


## Every mesh under [param root] drawn with a shader that has `instance uniform`s gets a copy of that material with
## plain `uniform`s; the copies are returned (one per original material).
static func plain_materials(root: Node) -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	var made := {}
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		var mat := mesh.material_override as ShaderMaterial
		if mat == null or mat.shader == null or not mat.shader.code.contains("instance uniform"):
			continue
		if not made.has(mat):
			made[mat] = plain_copy(mat)
			out.append(made[mat])
		mesh.material_override = made[mat]
	return out


## One plain shader per source shader: every arms rebuild reuses it, so its variants link once a session. A fresh
## Shader per copy re-links all its variants (90-530 ms each in a browser) on every rebuild (fc-first-use-bench-1).
static var _plain_shaders: Dictionary = {}


static func plain_shader(source: Shader) -> Shader:
	var shader: Shader = _plain_shaders.get(source)
	if shader == null:
		shader = Shader.new()
		shader.code = source.code.replace("instance uniform", "uniform")
		_plain_shaders[source] = shader
	return shader


static func plain_copy(mat: ShaderMaterial) -> ShaderMaterial:
	var copy := ShaderMaterial.new()
	copy.shader = plain_shader(mat.shader)
	for param in mat.shader.get_shader_uniform_list():
		var uname: StringName = param["name"]
		if uname != &"draw_depth" and uname != &"draw_eye":
			copy.set_shader_parameter(uname, mat.get_shader_parameter(uname))
	return copy

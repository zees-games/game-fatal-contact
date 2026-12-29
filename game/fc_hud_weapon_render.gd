extends Node

## The weapon pictures of the horizontal loadout row: each carried weapon's own textured model, lit, side-on with the muzzle to the
## right, rendered once (`UPDATE_ONCE`) into a small transparent viewport that renders nothing afterwards. With no display, no model
## of its own or before the render is done, [method texture] is null and the row draws the sprite.

const FcModern := preload("fc_modern.gd")
## The aspect of the row's picture well, at about twice the largest it is drawn.
const RENDER := Vector2i(384, 160)
## Frames after a build before its picture is handed out.
const SETTLE_FRAMES := 2

## model path -> its SubViewport, or null for one that keeps its sprite; and the frame each was built in.
var _views: Dictionary[String, SubViewport] = {}
var _built_at: Dictionary[String, int] = {}
var _built_frame := -1


## The picture of weapon [param id], or null (ask [method pending] whether to ask again).
func texture(id: StringName) -> Texture2D:
	var art := _art(id)
	if art == null:
		return null
	if not _views.has(art.model_path):
		_build(art)
		return null
	var view: SubViewport = _views[art.model_path]
	return view.get_texture() if view != null and _settled(art.model_path) else null


## Whether a picture of [param id] is still on its way.
func pending(id: StringName) -> bool:
	var art := _art(id)
	if art == null:
		return false
	if not _views.has(art.model_path):
		return true
	return _views[art.model_path] != null and not _settled(art.model_path)


func _settled(path: String) -> bool:
	return Engine.get_process_frames() - int(_built_at[path]) >= SETTLE_FRAMES


## The art to render for [param id]; null with no display, no model, or a gun drawn with another gun's model.
func _art(id: StringName) -> AwWeaponVisual:
	if DisplayServer.get_name() == "headless" or id == &"":
		return null
	if FcModern.ids().has(id) and not AwWeaponArt._OWN.has(id):
		return null
	var art := AwWeaponArtTable.get_art(id)
	return art if art != null and art.model_path != "" else null


## One build a frame, after the model's read off the main thread.
func _build(art: AwWeaponVisual) -> void:
	var frame := Engine.get_process_frames()
	if frame == _built_frame:
		return
	if AwModelCache.request(art.model_path) and AwModelCache.reading(art.model_path):
		return
	_built_frame = frame
	var model := AwModelCache.instantiate(art.model_path)
	if model == null:
		_views[art.model_path] = null
		return
	var view := _studio()
	var forward := art.model_forward.normalized()
	var turn := Basis.IDENTITY
	if forward.is_equal_approx(Vector3.LEFT):
		turn = Basis(Vector3.UP, PI)
	elif not forward.is_equal_approx(Vector3.RIGHT):
		turn = Basis(Quaternion(forward, Vector3.RIGHT))
	var box := Transform3D(turn, Vector3.ZERO) * AwModelCache.bounds(art.model_path)
	model.basis = turn
	model.position = -box.get_center()
	model.process_mode = Node.PROCESS_MODE_DISABLED
	view.add_child(model)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.position = Vector3(0.0, 0.0, 10.0)
	camera.size = maxf(box.size.x, box.size.y * float(RENDER.x) / float(RENDER.y)) * 1.04
	view.add_child(camera)
	add_child(view)
	camera.current = true
	_views[art.model_path] = view
	_built_at[art.model_path] = frame


## An empty viewport with its own world, a key light from above the camera and a soft ambient.
func _studio() -> SubViewport:
	var view := SubViewport.new()
	view.size = RENDER
	view.transparent_bg = true
	view.own_world_3d = true
	view.positional_shadow_atlas_size = 0
	view.msaa_3d = Viewport.MSAA_DISABLED if (GSPlatform.is_web() or RenderingServer.get_current_rendering_method() == "gl_compatibility") else Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	var environment := Environment.new()
	environment.background_mode = Environment.BG_CLEAR_COLOR
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.85, 0.89, 0.98)
	environment.ambient_light_energy = 0.8
	var holder := WorldEnvironment.new()
	holder.environment = environment
	view.add_child(holder)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40.0, -30.0, 0.0)
	sun.light_energy = 1.6
	view.add_child(sun)
	return view

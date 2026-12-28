extends "res://tools/motion_course/lab.gd"
## Film strips of a gait change: the gait settings off (upper row of a pair) and on (lower), every other frame from the change.

const CELL := Vector2i(200, 300)
const COLS := 16
## Scenario: the moment (s) its strip starts at, a little before the change.
const CUTS := {"run": [0.45, 2.95], "sprint": [0.45, 2.95], "sprint_held": [2.95], "sprint_walk": [2.45], "sprint_slowed": [2.45], "walk": [0.45, 2.95]}

var _views: Array[SubViewport] = []
var _cams: Array[Camera3D] = []
var _on: Dictionary = {}


func _ready() -> void:
	get_tree().create_timer(900.0).timeout.connect(func() -> void: get_tree().quit(2))
	print("Using Device seen by the film: ", RenderingServer.get_video_adapter_name())
	_t = (load("res://game/fc_player_tunables.gd") as GDScript).call(&"make")
	_read_gait(PackedStringArray())
	_on = _gait
	_figure_script = load("res://game/fc_player_figure.gd")
	_team_bodies = load("res://game/fc_team_bodies.gd")
	_fingers = load("res://game/fc_body_fingers.gd")
	DirAccess.make_dir_recursive_absolute("res://screenshots/gait_strip")
	_stage()
	await _run_all()
	print("STRIP_DONE")
	get_tree().quit(0)


func _stage() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.6, 0.66, 0.72)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.9, 0.9, 0.92)
	environment.ambient_light_energy = 0.9
	var world := WorldEnvironment.new()
	world.environment = environment
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, 60.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)
	var grid := Image.create(128, 128, true, Image.FORMAT_RGB8)
	grid.fill(Color(0.55, 0.55, 0.55))
	grid.fill_rect(Rect2i(0, 0, 64, 64), Color(0.36, 0.36, 0.36))
	grid.fill_rect(Rect2i(64, 64, 64, 64), Color(0.36, 0.36, 0.36))
	grid.generate_mipmaps()
	var paint := StandardMaterial3D.new()
	paint.albedo_texture = ImageTexture.create_from_image(grid)
	paint.uv1_scale = Vector3(200.0, 200.0, 1.0)
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(100.0, 100.0)
	mesh.material = paint
	var ground := MeshInstance3D.new()
	ground.mesh = mesh
	add_child(ground)
	var watchers: Array = (load("res://addons/gs_player_char/nodes/gs_humanoid_frames.gd") as GDScript).get(&"watchers")
	for i: int in 2:
		var view := SubViewport.new()
		view.size = CELL
		view.msaa_3d = Viewport.MSAA_4X
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		view.world_3d = get_viewport().find_world_3d()
		add_child(view)
		var camera := Camera3D.new()
		camera.fov = 30.0
		view.add_child(camera)
		camera.current = true
		watchers.append(camera)
		_views.append(view)
		_cams.append(camera)


func _scenario(name: String, seconds: float, script: Callable, _ids: Array = [1]) -> void:
	if not CUTS.has(name):
		return
	var bodies: Array = []
	for i: int in 2:
		_gait = {&"start_run_accel": 0.0, &"brake_accel": 0.0, &"sprint_min_speed": 0.0} if i == 0 else _on
		bodies.append(_state(1, Vector3(40.0 * i, 0.0, 0.0)))
	for i: int in 60:
		for s: Dictionary in bodies:
			_step(s, {})
		await get_tree().process_frame
	var cuts: Array = CUTS[name]
	var sheet: Image = null
	for i: int in int(seconds / DT):
		for n: int in 2:
			var s: Dictionary = bodies[n]
			_step(s, script.call(i * DT))
			var look := Vector3(s.pos.x, 0.7, s.pos.z)
			_cams[n].look_at_from_position(look + Vector3(3.6, 0.35, -0.6), look)
		await get_tree().process_frame
		for c: int in cuts.size():
			var since := i - roundi(float(cuts[c]) / DT)
			if since < 0 or since % 2 != 0 or since / 2 >= COLS:
				continue
			await RenderingServer.frame_post_draw
			for n: int in 2:
				var image := _views[n].get_texture().get_image()
				if sheet == null:
					sheet = Image.create(CELL.x * COLS, CELL.y * 2 * cuts.size(), false, image.get_format())
				sheet.blit_rect(image, Rect2i(Vector2i.ZERO, CELL), Vector2i(CELL.x * (since / 2), CELL.y * (c * 2 + n)))
	sheet.save_png("res://screenshots/gait_strip/%s.png" % name)
	print("filmed ", name)
	for s: Dictionary in bodies:
		s.figure.queue_free()

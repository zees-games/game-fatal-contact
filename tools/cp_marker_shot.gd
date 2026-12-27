extends SceneTree
## Renders the control point emblems, the through-wall world markers and the HUD row to screenshots/cp_markers.png.
##   gpu.sh shot <tree> xvfb-run -a godot --path . --resolution 1280x720 --script tools/cp_marker_shot.gd

const OUT := "res://screenshots/cp_markers.png"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var sky := WorldEnvironment.new()
	sky.environment = Environment.new()
	sky.environment.background_mode = Environment.BG_COLOR
	sky.environment.background_color = Color(0.55, 0.68, 0.82)
	world.add_child(sky)
	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 2.2, 0.0)
	world.add_child(camera)
	_box(world, Vector3(0.0, -0.5, -20.0), Vector3(60.0, 1.0, 60.0), Color(0.35, 0.33, 0.28))
	_box(world, Vector3(8.0, 3.0, -12.0), Vector3(9.0, 6.0, 0.5), Color(0.42, 0.3, 0.24))
	var line: Array[GSObjective] = []
	var at := [Vector3(-6.0, 0.0, -14.0), Vector3(0.5, 0.0, -20.0), Vector3(9.0, 0.0, -18.0)]
	for i in 3:
		var area := GSObjectiveArea.cylinder(at[i], 4.0, 3.0)
		var obj := GSObjective.new(GSObjectiveDef.capture([&"a", &"b", &"c"][i], area, 600))
		obj.def.label = ["A", "B", "C"][i]
		obj.owner_team = [1, 0, 2][i]
		line.append(obj)
	var view: Node3D = load("res://game/fc_cp_view.gd").new()
	world.add_child(view)
	view._build(line)
	for i in 3:
		view._paint(view._marks[i], Vector3(line[i].owner_team, 1 if i == 1 else 0, 0.65 if i == 1 else 0.0))
	var hud: Control = load("res://game/fc_hud_control_points.gd").new()
	root.add_child(hud)
	hud.position = Vector2(440.0, 40.0)
	hud.size = Vector2(400.0, 44.0)
	var rows: Array[Dictionary] = []
	rows.append({"label": "A", "owner": 1, "capturing": 0, "progress": 0.0, "locked": true})
	rows.append({"label": "B", "owner": 0, "capturing": 1, "progress": 0.65, "locked": false})
	rows.append({"label": "C", "owner": 2, "capturing": 0, "progress": 0.0, "locked": false})
	hud.present(rows)
	for _i in 40:
		await process_frame
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute("res://screenshots")
	print("cp_marker_shot: ", error_string(root.get_texture().get_image().save_png(OUT)))
	quit()


func _box(parent: Node3D, at: Vector3, size: Vector3, colour: Color) -> void:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	var fill := StandardMaterial3D.new()
	fill.albedo_color = colour
	fill.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material_override = fill
	mesh.position = at
	parent.add_child(mesh)

extends SceneTree
## One frame per loose item over a 0.25 m checker floor: dropped weapons (drop_*), rounds and thrown things in flight seen from
## the side with +X the flight (fly_*), the thrown knife (fly_knife*) and pickups (pick_*). Each line prints the item's mesh
## size and lowest point over the floor. xvfb-run -a godot --path . --resolution 640x360 --script tools/render_dropfx.gd -- [drop fly pick]

const Wiring := preload("../game/fc_weapon_drop_wiring.gd")
const Drops := preload("../game/fc_drops.gd")
const ProjectileView := preload("../game/fc_projectile_view.gd")

const OUT := "res://screenshots/dropfx"
const FLIGHT_HEIGHT := 1.0

var _cam: Camera3D


func _initialize() -> void:
	preload("../game/fc_weapon_roles.gd").ensure()
	Engine.physics_ticks_per_second = 64
	DirAccess.make_dir_recursive_absolute(OUT)
	_stage()
	_run.call_deferred()


func _run() -> void:
	var want := OS.get_cmdline_user_args()
	if want.is_empty() or want.has("pick"):
		await _pickups()
	if want.is_empty() or want.has("fly"):
		await _flying()
		await _knife()
	if want.is_empty() or want.has("drop"):
		await _dropped()
	quit()


func _stage() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20, 1, 20)
	shape.shape = box
	floor_body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(20, 20)
	var image := Image.create(2, 2, false, Image.FORMAT_RGB8)
	image.fill(Color(0.42, 0.45, 0.5))
	image.set_pixel(0, 0, Color(0.55, 0.58, 0.63))
	image.set_pixel(1, 1, Color(0.55, 0.58, 0.63))
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(image)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.uv1_scale = Vector3(40, 40, 1)
	plane.material = mat
	mesh.mesh = plane
	mesh.position.y = 0.5
	floor_body.add_child(mesh)
	floor_body.position.y = -0.5
	root.add_child(floor_body)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	root.add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.6, 0.7, 0.8)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.7, 0.7, 0.7)
	root.add_child(env)
	_cam = Camera3D.new()
	_cam.fov = 35.0
	_cam.near = 0.02
	root.add_child(_cam)


## The box around every visible mesh under [param node], in the world.
static func _bounds(node: Node) -> AABB:
	var box := AABB()
	for found: Node in node.find_children("*", "MeshInstance3D", true, false):
		var mi := found as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var here := mi.global_transform * mi.mesh.get_aabb()
		box = here if box.size == Vector3.ZERO else box.merge(here)
	return box


## Frames [param subject] from [param direction] and saves it, printing its size and floor clearance.
func _snap(subject: Node3D, file: String, direction: Vector3) -> void:
	await process_frame
	var box := _bounds(subject)
	var centre := box.get_center() if box.size != Vector3.ZERO else subject.global_position
	var reach := clampf(box.size.length(), 0.25, 4.0)
	_cam.look_at_from_position(centre + direction.normalized() * reach * 1.9, centre)
	await process_frame
	await RenderingServer.frame_post_draw
	var _e := root.get_texture().get_image().save_png("%s/%s.png" % [OUT, file])
	print("SHOT %s size=(%.3f %.3f %.3f) low=%.3f" % [file, box.size.x, box.size.y, box.size.z, box.position.y])


func _pickups() -> void:
	for kind: int in [Drops.Kind.POINT, Drops.Kind.HEALTH, Drops.Kind.AMMO]:
		for scale: float in [1.0, 2.2]:
			var node: Node3D = Drops._model(kind)
			root.add_child(node)
			node.scale = Vector3.ONE * scale
			node.position.y = 0.45
			node.rotate_y(0.5)
			await _snap(node, "pick_%s_%d" % [str(Drops.Kind.keys()[kind]).to_lower(), int(scale * 10.0)], Vector3(0.3, 0.35, 1.0))
			node.free()


func _flying() -> void:
	var view := ProjectileView.new()
	root.add_child(view)
	var table: Dictionary = AwWeaponCatalogue.table()
	for id: StringName in table:
		var def := table[id] as GSWeaponDef
		var fused := def != null and def.tags.has(&"thrown")
		if not fused and not view._has_missile(id):
			continue
		var node: Node3D = view._make(id, fused)
		view.add_child(node)
		node.position.y = FLIGHT_HEIGHT
		if not fused:
			node.look_at(node.position + Vector3.RIGHT, Vector3.UP)
		# The trail's puffs are world-space and this round stands still: hidden, so the round itself is judged.
		if node.has_meta(&"trail"):
			(node.get_meta(&"trail") as CPUParticles3D).visible = false
		await _snap(node, "fly_%s" % id, Vector3(0.0, 0.15, 1.0))
		await _snap(node, "fly_%s_back" % id, Vector3(-1.0, 0.3, 0.45))
		node.free()
	view.free()


## The thrown knife as GSWeaponKnives draws it, flying toward +X (unspun) and lying.
func _knife() -> void:
	var knives := GSWeaponKnives.new()
	knives.look_of = Wiring.look
	root.add_child(knives)
	knives.set_physics_process(false)
	knives.set_process(false)
	var at := Vector3(0.0, FLIGHT_HEIGHT, 0.0)
	knives.is_authority = false
	knives.mirror(1, 0, GSWeaponKnives.Phase.FLY, 0, at, Vector3(20.0, 0.0, 0.0))
	var knife: GSWeaponKnives.Knife = knives.entries()[0]
	GSSimKnives.new().draw(knives, 0.0)
	await _snap(knife.holder, "fly_knife", Vector3(0.0, 0.15, 1.0))
	await _snap(knife.holder, "fly_knife_top", Vector3(0.0, 1.0, 0.05))
	knife.phase = GSWeaponKnives.Phase.REST
	knife.at = Vector3.ZERO
	GSSimKnives.new().draw(knives, 0.0)
	await _snap(knife.holder, "fly_knife_lying", Vector3(0.0, 0.5, 1.0))
	knives.free()


func _dropped() -> void:
	var ids: Array = AwWeaponArtTable.table().keys()
	ids.sort()
	for id: StringName in ids:
		var server := GSWeaponDrops.new()
		server.is_authority = true
		server.draws = false
		server.look_of = Wiring.look
		var client := GSWeaponDrops.new()
		client.draws = true
		client.look_of = Wiring.look
		root.add_child(server)
		root.add_child(client)
		server.dropped.connect(func(i: int, s: Dictionary, at: Transform3D, v: Vector3, _o: int) -> void: client.mirror_drop(i, s, at, v))
		var rested := [false]
		server.settled.connect(func(i: int, at: Transform3D) -> void:
			client.mirror_settled(i, at)
			rested[0] = true)
		var _n := server.spawn({"id": id, "magazine": 1, "reserve": 1}, Vector3(0.0, 0.8, 0.0), Vector3(0.2, 0.0, 0.2), 0)
		for tick in 256:
			await physics_frame
			if rested[0]:
				break
		for tick in 30:
			await process_frame
		if not rested[0]:
			print("UNSETTLED %s" % id)
		await _snap(client, "drop_%s" % id, Vector3(0.35, 0.7, 1.0))
		server.free()
		client.free()

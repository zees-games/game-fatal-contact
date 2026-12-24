extends "fp_light_probe.gd"

## Why the gun changes when it touches a wall: one paused real-match frame, the gun drawn by the player's camera (`main`) and by the
## wall-free second camera (`wall`), and each again with one thing changed. Run by gpu.sh shot. Prints `GUNWALL {json}` lines.

const SETTLE_FRAMES := 8


func _probe(map_id: String, weapon: String, _body: String) -> void:
	var model: AwViewModel = null
	for n in root.find_children("*", "Node3D", true, false):
		if n is AwViewModel and (n as AwViewModel).is_visible_in_tree():
			model = n
	var camera := root.get_camera_3d()
	if model == null or camera == null or model._overlay == null:
		printerr("gun_wall_probe: %s %s: no view model or no second camera" % [map_id, weapon])
		errors += 1
		return
	var bit := 1 << (model.view_layer - 1)
	paused = true
	var lights: Array[Node] = root.find_children("*", "Light3D", true, false)
	var others: Array[Node] = []
	for kind: String in ["ReflectionProbe", "LightmapGI", "VoxelGI", "Decal", "FogVolume"]:
		others.append_array(root.find_children("*", kind, true, false))
	for n: Node in lights + others:
		var v := n as VisualInstance3D
		var row := {"map": map_id, "class": n.get_class(), "path": str(n.get_path()).right(90), "layers": v.layers,
			"shown": v.is_visible_in_tree(), "away": snappedf(v.global_position.distance_to(camera.global_position), 0.1)}
		if n is Light3D:
			row["cull"] = (n as Light3D).light_cull_mask
			row["energy"] = snappedf((n as Light3D).light_energy, 0.01)
		if n is OmniLight3D:
			row["range"] = (n as OmniLight3D).omni_range
		print("GUNWALL " + JSON.stringify(row))
	print("GUNWALL " + JSON.stringify({"map": map_id, "view_bit": bit, "camera_at": str(camera.global_position), "camera_env": camera.environment != null}))

	var images := {}
	images["main"] = await _shot(model, camera, false)
	images["wall"] = await _shot(model, camera, true)
	# The player's camera with one kind of world node taken away: the one that moves `main` to `wall` is what the second camera lacks.
	var local := lights.filter(func(l: Node) -> bool: return l is OmniLight3D or l is SpotLight3D)
	var suns := lights.filter(func(l: Node) -> bool: return l is DirectionalLight3D and not l.is_in_group(AwViewModel.VIEW_LIGHT_GROUP))
	for pair: Array in [["nolamps", local], ["nosuns", suns], ["noprobes", others]]:
		var was: Array = []
		for n: Node in pair[1]:
			was.append((n as Node3D).visible)
			(n as Node3D).visible = false
		images["main_" + String(pair[0])] = await _shot(model, camera, false)
		for i in was.size():
			(pair[1][i] as Node3D).visible = was[i]
	# The second camera with each kind put on the gun's layer.
	for pair: Array in [["lamps", local], ["suns", suns], ["probes", others]]:
		var was: Array = []
		for n: Node in pair[1]:
			was.append((n as VisualInstance3D).layers)
			(n as VisualInstance3D).layers |= bit
		images["wall_" + String(pair[0])] = await _shot(model, camera, true)
		for i in was.size():
			(pair[1][i] as VisualInstance3D).layers = was[i]

	var flat := StandardMaterial3D.new()
	flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flat.albedo_color = Color(1, 0, 1)
	var overrides: Array = []
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mesh.is_visible_in_tree() and mesh.mesh != null:
			overrides.append([mesh, mesh.material_override])
			mesh.material_override = flat
	var mask: Image = await _shot(model, camera, false)
	for o: Array in overrides:
		(o[0] as MeshInstance3D).material_override = o[1]
	var gun: Array[Vector2i] = []
	for y in range(0, mask.get_height(), 2):
		for x in range(0, mask.get_width(), 2):
			var c := mask.get_pixel(x, y)
			if c.r > 0.8 and c.g < 0.3 and c.b > 0.8:
				gun.append(Vector2i(x, y))
	for variant: String in images:
		var image: Image = images[variant]
		var sum := 0.0
		for at in gun:
			sum += image.get_pixelv(at).get_luminance()
		print("GUNWALL " + JSON.stringify({"map": map_id, "weapon": weapon, "variant": variant, "gun_mean": snappedf(sum * 255.0 / maf(gun.size()), 0.1), "pixels": gun.size()}))
		image.save_png("%s/%s_%s_%s.png" % [out_dir, map_id, weapon, variant])
	await _mip_trial(map_id, weapon, model, camera, gun)
	paused = false


## Texture mip bias against a 2x supersampled frame of the same pose, the gun stepped a quarter pixel at a time: `error` is how far
## a variant is from the supersampled gun (blur and aliasing both), `flicker` the frame-to-frame change over the reference's.
func _mip_trial(map_id: String, weapon: String, model: AwViewModel, camera: Camera3D, gun: Array[Vector2i]) -> void:
	var home := model.position
	var base_bias := root.texture_mipmap_bias
	var base_scale := root.scaling_3d_scale
	var reference: Array[PackedFloat32Array] = []
	var flicker_of := 0.0
	for variant: Array in [["ss2", 0.0, 2.0], ["bias0", 0.0, 1.0], ["bias038", -0.375, 1.0], ["bias075", -0.75, 1.0]]:
		root.texture_mipmap_bias = base_bias + float(variant[1])
		root.scaling_3d_scale = base_scale * float(variant[2])
		var frames: Array[PackedFloat32Array] = []
		for step in 9:
			model.position = home + Vector3(step * 0.00012, step * 0.00005, 0.0)
			var image: Image = await _shot(model, camera, false)
			if step == 0:
				image.save_png("%s/%s_%s_%s.png" % [out_dir, map_id, weapon, variant[0]])
			var values := PackedFloat32Array()
			for at in gun:
				values.append(image.get_pixelv(at).get_luminance() * 255.0)
			frames.append(values)
		var flicker := 0.0
		var error := 0.0
		for step in frames.size():
			for i in gun.size():
				if step > 0:
					flicker += absf(frames[step][i] - frames[step - 1][i])
				if not reference.is_empty():
					error += absf(frames[step][i] - reference[step][i])
		flicker /= maf(gun.size() * (frames.size() - 1))
		if reference.is_empty():
			reference = frames
			flicker_of = flicker
		print("GUNWALL " + JSON.stringify({"map": map_id, "weapon": weapon, "variant": variant[0], "mip_base": base_bias, "scale": root.scaling_3d_scale,
			"error": snappedf(error / maf(gun.size() * frames.size()), 0.001), "flicker": snappedf(flicker / maxf(flicker_of, 0.001), 0.001)}))
	model.position = home
	root.texture_mipmap_bias = base_bias
	root.scaling_3d_scale = base_scale


func _shot(model: AwViewModel, camera: Camera3D, second: bool) -> Image:
	for i in SETTLE_FRAMES:
		model._overlay.update(second, camera)
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	model._overlay.update(false, null)
	return image

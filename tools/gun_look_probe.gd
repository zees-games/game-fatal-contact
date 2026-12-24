extends "fp_light_probe.gd"

## One cause at a time of a flat or soft first-person gun: a paused real-match frame, drawn once per variant. Run by gpu.sh shot.
##   --variants "shipped;raw=raw:1;key2=key:2+fill:0.5"   name=knob:value+knob:value; tools/gun_look_measure.py measures the frames.
## Prints one `GUNCOST {json}` per variant: median GPU and CPU ms of the main view, and the video memory in use.
## Saves <map>_<weapon>_<variant>.png and <map>_<weapon>__mask.png (the gun's own pixels are magenta).

const SETTLE_FRAMES := 8
const COST_FRAMES := 90

## Material knobs: raw, metal, rough, spec, detail, detail_n, normal, ngreen (1: green inverted), lift, source (1 painted, 2 BC7, 3 BC1).
## Light knobs: key, fill, lightlayers (the view lights' own layer mask). Picture knobs: ambient, exposure, contrast, saturation, reflect,
## msaa, taa, fxaa, scale, bias, preset (0 low to 3 ultra, through the settings menu's own Quality row), blur (GSFxGraphics.texture_blur;
## 3 is the blur low and medium had before gs-fx level 22), overlay (1: the wall-free pass draws the gun, as when it touches a wall), first ([method _first_live]).
var variants: PackedStringArray = ["shipped", "raw=raw:1", "nodetail=detail:0", "nolights=key:0+fill:0"]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--variants" and i + 1 < args.size():
			variants = args[i + 1].split(";", false)
	super._initialize()


func _probe(map_id: String, weapon: String, _body: String) -> void:
	var model: AwViewModel = null
	var lights: Array[DirectionalLight3D] = []
	for n in root.find_children("*", "Node3D", true, false):
		if n is AwViewModel and (n as AwViewModel).is_visible_in_tree():
			model = n
		elif n is DirectionalLight3D and n.is_in_group(AwViewModel.VIEW_LIGHT_GROUP) and (n as Node3D).is_visible_in_tree():
			lights.append(n)
	var camera := root.get_camera_3d()
	if model == null or camera == null:
		printerr("gun_look_probe: %s %s: no view model" % [map_id, weapon])
		errors += 1
		return
	var surfaces := _surfaces(model)
	var environment := camera.environment if camera.environment != null else root.find_world_3d().environment
	print("GUNLOOK " + JSON.stringify(_facts(map_id, weapon, surfaces, environment, lights)))
	paused = true
	for entry in variants:
		var parts := entry.split("=", true, 1)
		var knobs := {}
		for pair in (parts[1].split("+", false) if parts.size() > 1 else PackedStringArray()):
			knobs[pair.get_slice(":", 0)] = pair.get_slice(":", 1).to_float()
		var settings: Object = client.presentation.settings
		var own_preset: StringName = settings.get_string(GSMenuGraphicsPresets.KEY)
		var own_blur := GSFxGraphics.texture_blur
		if knobs.has("preset"):
			var res: GSResult = settings.set_value(GSMenuGraphicsPresets.KEY, GSMenuGraphicsPresets.NAMES[int(knobs["preset"])])
			if not res.ok:
				printerr("gun_look_probe: preset %s: %s" % [knobs["preset"], res])
				errors += 1
		if knobs.has("blur"):
			GSFxGraphics.texture_blur = knobs["blur"]
			for graphics: GSFxGraphics in root.find_children("*", "GSFxGraphics", true, false):
				graphics.apply_mip_bias(root)
		var undo := _turn(knobs, surfaces, environment, lights)
		if knobs.has("first") and model._overlay != null:
			await _first_live(model, camera, int(knobs["first"]), "%s_%s_%s" % [map_id, weapon, parts[0]])
		if model._overlay != null:
			model._overlay.update(knobs.get("overlay", 0.0) > 0.0, camera)
		(await _settled()).save_png("%s/%s_%s_%s.png" % [out_dir, map_id, weapon, parts[0]])
		print("GUNCOST " + JSON.stringify(await _cost(map_id, weapon, parts[0])))
		if model._overlay != null:
			model._overlay.update(false, null)
		for step: Array in undo:
			(step[0] as Object).set(step[1], step[2])
		if knobs.has("blur"):
			GSFxGraphics.texture_blur = own_blur
			for graphics: GSFxGraphics in root.find_children("*", "GSFxGraphics", true, false):
				graphics.apply_mip_bias(root)
		if knobs.has("preset"):
			var _back: GSResult = settings.set_value(GSMenuGraphicsPresets.KEY, own_preset)
	var flat := StandardMaterial3D.new()
	flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flat.albedo_color = Color(1, 0, 1)
	for s: Array in surfaces:
		(s[0] as MeshInstance3D).set_surface_override_material(s[1], flat)
	(await _settled()).save_png("%s/%s_%s__mask.png" % [out_dir, map_id, weapon])
	for s: Array in surfaces:
		(s[0] as MeshInstance3D).set_surface_override_material(s[1], s[2])
	paused = false


## The main view's median cost over [constant COST_FRAMES] frames with the picture held still, and the render state it had.
func _cost(map_id: String, weapon: String, variant: String) -> Dictionary:
	var view := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(view, true)
	var gpu: Array[float] = []
	var cpu: Array[float] = []
	for i in COST_FRAMES + 10:
		await RenderingServer.frame_post_draw
		if i >= 10:
			gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(view))
			cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(view))
	RenderingServer.viewport_set_measure_render_time(view, false)
	gpu.sort()
	cpu.sort()
	var mb := 1.0 / 1048576.0
	return {"map": map_id, "weapon": weapon, "variant": variant, "gpu_ms": snappedf(gpu[COST_FRAMES / 2], 0.001), "cpu_ms": snappedf(cpu[COST_FRAMES / 2], 0.001),
		"vram_mb": snappedf(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) * mb, 0.1),
		"texture_mb": snappedf(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED) * mb, 0.1),
		"bias": root.texture_mipmap_bias, "aniso": root.anisotropic_filtering_level, "scale": root.scaling_3d_scale}


## The wall-free port's own picture on its first live frame against its settled one, for a port no canvas ever used (_unused.png, a parked
## kill-view spare) and for one that was live before (_again.png). [param how] 1: as shipped, a wrong frame is an error. 2: the port only
## waits for its texture to be used, the fault itself.
func _first_live(model: AwViewModel, camera: Camera3D, how: int, file: String) -> void:
	var overlay := AwViewOverlay.new()
	model.add_child(overlay)
	overlay.setup(model, int(round(log(float(model._overlay._layer_mask)) / log(2.0))) + 1)
	await _settled()
	var firsts := {}
	for kind: String in ["unused", "again"]:
		overlay.update(true, camera)
		if how == 2:
			overlay._viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
		await RenderingServer.frame_post_draw
		firsts[kind] = overlay._viewport.get_texture().get_image()
		root.get_texture().get_image().save_png("%s/%s_%s.png" % [out_dir, file, kind])
		await _settled()
		firsts["settled"] = overlay._viewport.get_texture().get_image()
		overlay.update(false, null)
		await _settled()
	overlay._canvas.queue_free()
	overlay.queue_free()
	for kind: String in ["unused", "again"]:
		(firsts[kind] as Image).save_png("%s/%s_%s_port.png" % [out_dir, file, kind])
		var wrong := _share_apart(firsts[kind], firsts["settled"])
		print("FIRSTLIVE %s %s %.4f" % [file, kind, wrong])
		if how == 1 and wrong > 0.002:
			printerr("gun_look_probe: %s: the first live frame (%s) is not the gun's" % [file, kind])
			errors += 1


func _share_apart(a: Image, b: Image) -> float:
	var small := Vector2i(480, 270)
	var one := a.duplicate() as Image
	var two := b.duplicate() as Image
	one.resize(small.x, small.y, Image.INTERPOLATE_BILINEAR)
	two.resize(small.x, small.y, Image.INTERPOLATE_BILINEAR)
	var apart := 0
	for y in small.y:
		for x in small.x:
			var p := one.get_pixel(x, y)
			var q := two.get_pixel(x, y)
			apart += int(absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b) + absf(p.a - q.a) > 0.15)
	return float(apart) / float(small.x * small.y)


func _settled() -> Image:
	for i in SETTLE_FRAMES:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


## Each drawn surface of the gun: [mesh, surface, its material, the material it was imported with].
func _surfaces(model: AwViewModel) -> Array:
	var sources := {}
	var made: Array = AwViewModel._view_materials.values()
	for i in made.size():
		sources[made[i]] = AwViewModel._view_sources[i]
	var out: Array = []
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if not mesh.is_visible_in_tree() or mesh.mesh == null:
			continue
		for s in mesh.mesh.get_surface_count():
			var material := mesh.get_surface_override_material(s) as BaseMaterial3D
			if material != null and AwViewModel._view_made.has(material):
				out.append([mesh, s, material, sources.get(material)])
	return out


## Applies [param knobs]; returns the [object, property, old value] steps that take them back.
func _turn(knobs: Dictionary, surfaces: Array, environment: Environment, lights: Array[DirectionalLight3D]) -> Array:
	var undo: Array = []
	for s: Array in surfaces:
		var material := (s[2] as BaseMaterial3D).duplicate() as BaseMaterial3D
		if knobs.has("raw") and s[3] is BaseMaterial3D:
			material = (s[3] as BaseMaterial3D).duplicate()
			material.disable_receive_shadows = true
			material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		_dress(material, knobs)
		(s[0] as MeshInstance3D).set_surface_override_material(s[1], material)
		undo.append([s[0], "surface_material_override/%d" % s[1], s[2]])
	var light_knobs := ["key", "fill"]
	for light in lights:
		if knobs.has("lightlayers"):
			_put(undo, light, &"layers", int(knobs["lightlayers"]))
	for i in mini(lights.size(), 2):
		if knobs.has(light_knobs[i]):
			_put(undo, lights[i], &"light_energy", knobs[light_knobs[i]])
	for pair: Array in [["ambient", &"ambient_light_energy"], ["exposure", &"tonemap_exposure"], ["contrast", &"adjustment_contrast"],
			["saturation", &"adjustment_saturation"], ["reflect", &"reflected_light_source"]]:
		if knobs.has(pair[0]):
			_put(undo, environment, pair[1], knobs[pair[0]])
	for pair: Array in [["msaa", &"msaa_3d"], ["taa", &"use_taa"], ["fxaa", &"screen_space_aa"], ["scale", &"scaling_3d_scale"],
			["bias", &"texture_mipmap_bias"]]:
		if knobs.has(pair[0]):
			_put(undo, root, pair[1], knobs[pair[0]])
	return undo


func _dress(material: BaseMaterial3D, knobs: Dictionary) -> void:
	if knobs.has("metal") and material.metallic > 0.0:
		material.metallic = knobs["metal"]
	if knobs.has("rough"):
		material.roughness *= float(knobs["rough"])
	if knobs.has("spec"):
		material.metallic_specular = knobs["spec"]
	if knobs.has("detail"):
		material.detail_enabled = float(knobs["detail"]) > 0.0
	if knobs.has("detail_n"):
		material.detail_normal = null
	if knobs.has("normal"):
		material.normal_scale = knobs["normal"]
	if knobs.has("lift"):
		var c := material.albedo_color
		material.albedo_color = Color(c.r * float(knobs["lift"]), c.g * float(knobs["lift"]), c.b * float(knobs["lift"]), c.a)
	if knobs.has("ngreen") and material.normal_texture != null and FileAccess.file_exists(material.normal_texture.resource_path):
		var slopes := Image.load_from_file(material.normal_texture.resource_path)
		if int(knobs["ngreen"]) == 1:
			slopes.convert(Image.FORMAT_RGB8)
			var bytes := slopes.get_data()
			for at in range(1, bytes.size(), 3):
				bytes[at] = 255 - bytes[at]
			slopes = Image.create_from_data(slopes.get_width(), slopes.get_height(), false, Image.FORMAT_RGB8, bytes)
		slopes.generate_mipmaps(true)
		material.normal_texture = ImageTexture.create_from_image(slopes)
	if knobs.has("source") and material.albedo_texture != null and FileAccess.file_exists(material.albedo_texture.resource_path):
		var painted := Image.load_from_file(material.albedo_texture.resource_path)
		painted.generate_mipmaps()
		if int(knobs["source"]) > 1:
			painted.compress(Image.COMPRESS_BPTC if int(knobs["source"]) == 2 else Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_SRGB)
		material.albedo_texture = ImageTexture.create_from_image(painted)


static func _put(undo: Array, on: Object, property: StringName, value: Variant) -> void:
	undo.append([on, property, on.get(property)])
	on.set(property, value)


## The render state the frames were drawn with, and what each surface is made of.
func _facts(map_id: String, weapon: String, surfaces: Array, e: Environment, lights: Array[DirectionalLight3D]) -> Dictionary:
	var made: Array = []
	for s: Array in surfaces:
		var m := s[2] as BaseMaterial3D
		var mesh := (s[0] as MeshInstance3D).mesh as ArrayMesh
		var arrays: int = mesh.surface_get_format(s[1]) if mesh != null else 0
		made.append({"mesh": String((s[0] as Node).name), "material": m.resource_name, "metallic": snappedf(m.metallic, 0.01),
			"rough": snappedf(m.roughness, 0.01), "spec": snappedf(m.metallic_specular, 0.01), "albedo": _texture(m.albedo_texture),
			"normal": _texture(m.normal_texture), "metal_map": _texture(m.metallic_texture), "rough_map": _texture(m.roughness_texture),
			"detail": m.detail_enabled, "tangents": arrays & Mesh.ARRAY_FORMAT_TANGENT != 0, "tint": m.albedo_color.to_html(false)})
	var energies: Array = []
	for light in lights:
		energies.append([snappedf(light.light_energy, 0.01), light.light_color.to_html(false), light.layers])
	return {"map": map_id, "weapon": weapon, "surfaces": made, "lights": energies, "size": str(root.size), "msaa": root.msaa_3d, "taa": root.use_taa,
		"fxaa": root.screen_space_aa, "scale": root.scaling_3d_scale, "bias": root.texture_mipmap_bias, "aniso": root.anisotropic_filtering_level,
		"background": e.background_mode, "ambient_source": e.ambient_light_source, "ambient": e.ambient_light_energy, "ambient_colour": e.ambient_light_color.to_html(false),
		"sky_share": e.ambient_light_sky_contribution, "reflect": e.reflected_light_source, "sky": e.sky != null, "tonemap": e.tonemap_mode, "exposure": e.tonemap_exposure,
		"white": e.tonemap_white, "contrast": e.adjustment_contrast if e.adjustment_enabled else 1.0, "ssao": e.ssao_enabled, "ssr": e.ssr_enabled}


static func _texture(t: Texture2D) -> String:
	if t == null:
		return ""
	var image := t.get_image()
	return "%dx%d f%d m%d" % [t.get_width(), t.get_height(), image.get_format() if image != null else -1, image.get_mipmap_count() if image != null else -1]

extends "real_match_avatars.gd"

## Luminance of the first-person gun and arms in a real match: `world` (view lights off, map suns on the view layer) against
## `shipped`, on the same paused frame; they should be close on a sunlit map. tools/fp_light_probe_shot.sh runs it and it
## prints one `FPPROBE {json}` line per map, body, weapon and variant, saving each frame.

## The variants after the first three: the player's own flashlight on as shipped, and on with its beam reaching the view layer.
const FLASH := ["flashlight", "flashlight_on_gun"]

## What each part of the light and the material adds, all with the flashlight on the gun: the frame the owner reported.
const PARTS := ["no_ambient", "untinted", "no_detail", "no_view_lights"]

const FcViewArms := preload("../game/fc_view_arms.gd")


func _run() -> void:
	var _scratch := FcPresentation.use_scratch_settings("fp_light_probe")
	DirAccess.make_dir_recursive_absolute(out_dir)
	await _boot("default")
	if tiers[0] == "high":
		var res: GSResult = client.presentation.settings.set_value(&"texture_quality", 2)
		if not res.ok:
			errors += 1
			printerr("fp_light_probe: high textures refused: %s" % str(res.error))
	var TeamBodies: Object = preload("../game/fc_team_bodies.gd")
	for map_id in maps:
		if not await _enter(map_id, modes[0]):
			printerr("fp_light_probe: %s did not reach a live match" % map_id)
			errors += 1
			continue
		for body in bodies:
			for weapon in weapons:
				var me: Node = await _arm(weapon)
				if me == null or not await _wear(me, body, TeamBodies, modes[0]):
					printerr("fp_light_probe: %s: no %s as %s" % [map_id, weapon, body])
					errors += 1
					continue
				me = await _arm(weapon)
				await _seconds(1.0)
				await _probe(map_id, weapon, body)
	print("VISUALQA_DONE %d errors" % errors)
	quit(1 if errors > 0 else 0)


func _probe(map_id: String, weapon: String, body: String) -> void:
	var camera := root.get_camera_3d()
	var model: AwViewModel = null
	var arms: Node3D = null
	var view_lights: Array[DirectionalLight3D] = []
	var suns: Array[DirectionalLight3D] = []
	var energies: Array = []
	for n in root.find_children("*", "Node3D", true, false):
		if n is AwViewModel and (n as AwViewModel).is_visible_in_tree():
			model = n
		elif n.get_script() == FcViewArms and (n as Node3D).is_visible_in_tree():
			arms = n
		elif n is DirectionalLight3D and (n as DirectionalLight3D).is_visible_in_tree():
			if n.is_in_group(AwViewModel.VIEW_LIGHT_GROUP):
				view_lights.append(n)
			else:
				suns.append(n)
				energies.append([snappedf(n.light_energy, 0.01), n.light_color.to_html(false)])
	if model == null or arms == null or camera == null:
		printerr("fp_light_probe: %s %s: model %s arms %s" % [map_id, weapon, model, arms])
		errors += 1
		return
	var bit := 1 << (model.view_layer - 1)
	paused = true
	var own: Array[float] = []
	for light in view_lights:
		own.append(light.light_energy)
	var flash: GSFlashlight = client.flash
	var variants: Array = ["shipped", "nolights", "world"]
	if flash != null and flash.beam != null:
		variants += FLASH + PARTS
	else:
		printerr("fp_light_probe: %s %s: no flashlight to switch on" % [map_id, weapon])
		errors += 1
	var env := root.get_world_3d().environment
	var mats := _materials(model)
	var tints: Array[Color] = []
	var details: Array[bool] = []
	for m in mats:
		tints.append(m.albedo_color)
		details.append(m.detail_enabled)
	var ambient := env.ambient_light_energy if env != null else 0.0
	print("FPPROBE " + JSON.stringify(_setup(map_id, weapon, env, mats)))
	for variant: String in variants:
		if env != null:
			env.ambient_light_energy = 0.0 if variant == "no_ambient" else ambient
		_vary(mats, tints, details, variant)
		if variant in FLASH or variant in PARTS:
			flash.apply_state({"on": true})
			flash.beam.light_cull_mask = (flash.beam.light_cull_mask | bit) if variant != "flashlight" else (flash.beam.light_cull_mask & ~bit)
		for i in view_lights.size():
			var light := view_lights[i]
			light.visible = not variant in ["nolights", "world", "no_view_lights"]
			light.light_energy = own[i]
		for sun in suns:
			sun.light_cull_mask = (sun.light_cull_mask | bit) if variant == "world" else (sun.light_cull_mask & ~bit)
		var row := {"map": map_id, "body": body, "weapon": weapon, "variant": variant, "suns": energies, "view_lights": view_lights.size()}
		row.merge(await _shoot(camera, arms, bit, "%s/%s_%s_%s_%s.png" % [out_dir, map_id, body, weapon, variant]))
		print("FPPROBE " + JSON.stringify(row))
	if env != null:
		env.ambient_light_energy = ambient
	_vary(mats, tints, details, "shipped")
	for i in view_lights.size():
		view_lights[i].visible = true
		view_lights[i].light_energy = own[i]
	for sun in suns:
		sun.light_cull_mask &= ~bit
	if flash != null and flash.beam != null:
		flash.beam.light_cull_mask &= ~bit
		flash.apply_state({"on": false})
	paused = false


## The materials as the variant wants them; "shipped" puts them back.
func _vary(mats: Array[BaseMaterial3D], tints: Array[Color], details: Array[bool], variant: String) -> void:
	for i in mats.size():
		mats[i].albedo_color = Color.WHITE if variant == "untinted" else tints[i]
		mats[i].detail_enabled = details[i] and variant != "no_detail"


## Saves the full frame and measures it against the same frame without arms, and without the first-person layer.
func _shoot(camera: Camera3D, arms: Node3D, bit: int, path: String) -> Dictionary:
	var full := await _grab()
	arms.visible = false
	var no_arms := await _grab()
	camera.cull_mask &= ~bit
	var bare := await _grab()
	camera.cull_mask |= bit
	arms.visible = true
	full.save_png(path)
	return _measure(full, no_arms, bare)


func _materials(model: Node) -> Array[BaseMaterial3D]:
	var out: Array[BaseMaterial3D] = []
	for n: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if n.mesh == null or not n.is_visible_in_tree():
			continue
		for i in n.mesh.get_surface_count():
			var m := n.get_active_material(i) as BaseMaterial3D
			if m != null and not out.has(m):
				out.append(m)
	return out


## The environment and every material the gun is drawn with, so a pale frame says which part made it pale.
func _setup(map_id: String, weapon: String, env: Environment, mats: Array[BaseMaterial3D]) -> Dictionary:
	var rows: Array = []
	for m in mats:
		var tex := m.albedo_texture
		var mean := ""
		if tex != null and tex.get_image() != null:
			var img := tex.get_image()
			if img.is_compressed():
				var _err := img.decompress()
			img.resize(1, 1, Image.INTERPOLATE_TRILINEAR)
			mean = img.get_pixel(0, 0).to_html(false)
		rows.append([m.resource_name, m.albedo_color.to_html(), str(m.albedo_color), tex.resource_path if tex != null else "",
			tex.get_width() if tex != null else 0, mean, m.metallic, m.roughness, m.emission_enabled, m.shading_mode, m.next_pass != null])
	var out := {"map": map_id, "weapon": weapon, "materials": rows}
	if env != null:
		out["env"] = [env.ambient_light_source, env.ambient_light_color.to_html(false), env.ambient_light_energy,
			env.ambient_light_sky_contribution, env.tonemap_mode, env.tonemap_exposure, env.tonemap_white, env.reflected_light_source]
	return out


func _grab() -> Image:
	for i in 3:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


## Mean colour (sRGB, 0-255) of the gun's pixels, the arms' and the world behind the whole frame.
func _measure(full: Image, no_arms: Image, bare: Image) -> Dictionary:
	var sums := {"gun": Color(0, 0, 0, 0), "arm": Color(0, 0, 0, 0), "world": Color(0, 0, 0, 0)}
	var counts := {"gun": 0, "arm": 0, "world": 0}
	for y in range(0, full.get_height(), 2):
		for x in range(0, full.get_width(), 2):
			var c := full.get_pixel(x, y)
			var part := "world"
			if _differs(c, no_arms.get_pixel(x, y)):
				part = "arm"
			elif _differs(c, bare.get_pixel(x, y)):
				part = "gun"
			sums[part] += c
			counts[part] += 1
	var out := {}
	for part: String in sums:
		var mean: Color = sums[part] / maf(counts[part])
		out[part] = [roundi(mean.get_luminance() * 255.0), mean.to_html(false), counts[part]]
	return out


static func maf(n: int) -> float:
	return float(maxi(n, 1))


static func _differs(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.04

extends "real_match_avatars.gd"

## Luminance of the first-person gun and arms in a real match, against the same pixels lit as the world lights other
## players (view lights off, the map's suns back on the view layer). The tree is paused, so every variant is the same frame.
## Run by tools/fp_light_probe_shot.sh; prints one `FPPROBE {json}` line per map, body, weapon and variant, saves each frame.
## Run `world` against `shipped`: they should be close on a sunlit map.

const FcViewArms := preload("../game/fc_view_arms.gd")


func _run() -> void:
	var _scratch := FcPresentation.use_scratch_settings("fp_light_probe")
	DirAccess.make_dir_recursive_absolute(out_dir)
	await _boot("default")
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
	for variant: String in ["shipped", "nolights", "world"]:
		for i in view_lights.size():
			var light := view_lights[i]
			light.visible = variant != "nolights" and variant != "world"
			light.light_energy = own[i]
		for sun in suns:
			sun.light_cull_mask = (sun.light_cull_mask | bit) if variant == "world" else (sun.light_cull_mask & ~bit)
		var full := await _grab()
		arms.visible = false
		var no_arms := await _grab()
		camera.cull_mask &= ~bit
		var bare := await _grab()
		camera.cull_mask |= bit
		arms.visible = true
		full.save_png("%s/%s_%s_%s_%s.png" % [out_dir, map_id, body, weapon, variant])
		var row := {"map": map_id, "body": body, "weapon": weapon, "variant": variant, "suns": energies, "view_lights": view_lights.size()}
		row.merge(_measure(full, no_arms, bare))
		print("FPPROBE " + JSON.stringify(row))
	for i in view_lights.size():
		view_lights[i].visible = true
		view_lights[i].light_energy = own[i]
	for sun in suns:
		sun.light_cull_mask &= ~bit
	paused = false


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

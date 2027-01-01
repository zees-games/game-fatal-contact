extends "res://tools/weapon_lab.gd"

## The player's own first-person view of every weapon, for Godot's movie writer: the lab's clip script played on the real map
## with the game's HUD, lighting and sound, nothing hidden. No frames are saved here: the movie holds picture and audio, and
## each clip prints "VMCLIP <weapon> <clip> <first movie frame> <frames>" for gs-game's gs_game_viewmodel_shot.sh to cut, and
## each weapon "VMMODEL <weapon> <model file>", so Nightly finds the asset it shows (the beamer is drawn with plasma_rifle).
##   tools/viewmodel_capture.sh [--only a,b]

var _movie_frame := 0
var _clip_first := 0
var _frame_due := 0


func _process(_delta: float) -> bool:
	_movie_frame += 1
	return false


## No lab room: the player stays where the match put them, turned to the longest open line so a wall does not fill the view.
func _build_lab() -> void:
	var me = client.get("player")
	me.health.invulnerable = true
	var sampler: Object = client.get("_sampler")
	if sampler == null:
		return
	var camera := me.camera as Camera3D
	var space := camera.get_world_3d().direct_space_state
	var best_yaw := float(sampler.get(&"yaw"))
	var best := -1.0
	for step in 24:
		var yaw := step * 15.0 - 180.0
		var reach := 0.0
		# The middle and both edges of the view, so a doorway beside a near wall does not win.
		for off in [-25.0, 0.0, 25.0]:
			var to := camera.global_position + Basis(Vector3.UP, deg_to_rad(yaw + off)) * Vector3.FORWARD * 40.0
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(camera.global_position, to))
			reach += camera.global_position.distance_to(hit.position) if not hit.is_empty() else 40.0
		if reach > best:
			best = reach
			best_yaw = yaw
	sampler.call(&"look_at_angles", best_yaw, 0.0)


## The HUD is part of what the player sees.
func _hide_ui() -> void:
	pass


## After the clips, when a late weapon pack has replaced any stand-in model.
func _first_person(id: StringName, def: GSWeaponDef, wdir: String, anims: PackedStringArray) -> void:
	await super(id, def, wdir, anims)
	var art: AwWeaponVisual = AwWeaponArtTable.get_art(id)
	if art != null and art.has_model():
		print("VMMODEL %s %s" % [id, art.model_path.get_file().get_basename()])


func _fp_animation(a: String, me, id: StringName, def: GSWeaponDef, wdir: String, other_slot: int) -> Dictionary:
	var res: Dictionary = await _run_clip(me, id, def, wdir) if a == "sprint" else await super(a, me, id, def, wdir, other_slot)
	if str(res.get("status", "")) != "ok":
		print("VMSKIP %s %s %s: %s" % [id, a, res.get("status", ""), res.get("why", "")])
	return res


## Sprinting as a player does it, with the keys held: the body moves, so the bob and the footsteps are real. It runs back
## between clips, so every weapon starts from the same open spot.
func _run_clip(me, id: StringName, def: GSWeaponDef, wdir: String) -> Dictionary:
	var res := {"status": "ok"}
	await _ensure_in_hand(me, id, def)
	var from: Vector3 = me.global_position
	await _clip(wdir, "fp_sprint", _f(48), func(i: int) -> void:
		if i == _f(4):
			_hold_run(true)
		elif i == _f(40):
			_hold_run(false), res)
	_hold_run(false)
	if from.distance_to(me.global_position) < 1.0:
		return {"status": "blocked", "why": "the player did not move"}
	var sampler: Object = client.get("_sampler")
	var yaw := float(sampler.get(&"yaw"))
	sampler.call(&"look_at_angles", yaw + 180.0, 0.0)
	_hold_run(true)
	await _wait(1.2)
	_hold_run(false)
	sampler.call(&"look_at_angles", yaw, 0.0)
	await _wait(0.5)
	return res


func _hold_run(on: bool) -> void:
	for action: StringName in [&"gs_fps_forward", &"gs_fps_sprint"]:
		if on:
			Input.action_press(action)
		else:
			Input.action_release(action)


## A reload left over from the clip before must not play into this one.
func _ensure_in_hand(me: Node, id: StringName, def: GSWeaponDef) -> void:
	await super(me, id, def)
	for i in fps * 12:
		if not me.arsenal.is_reloading():
			break
		await process_frame
	_refill(me, def)


func _clear_dir(_d: String) -> void:
	_clip_first = _movie_frame
	_frame_due = Time.get_ticks_usec()


## Never faster than real time: the game's sound gates (casings, dry clicks, cooldowns) run on the wall clock.
func _save_frame(_d: String, _i: int, _vp: Viewport = null) -> void:
	_frame_due = maxi(_frame_due + 1000000 / fps, Time.get_ticks_usec() - 1000000 / fps)
	OS.delay_usec(maxi(0, _frame_due - Time.get_ticks_usec()))
	await process_frame
	await RenderingServer.frame_post_draw


func _finish_clip(wdir: String, key: String, _count: int) -> void:
	print("VMCLIP %s %s %d %d" % [wdir.get_file(), key.trim_prefix("fp_"), _clip_first, _movie_frame - _clip_first])

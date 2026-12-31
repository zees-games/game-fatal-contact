extends "res://tools/weapon_lab.gd"

## The player's own first-person view of every weapon, for Godot's movie writer: the lab's clip script played on the real map
## with the game's HUD, lighting and sound, nothing hidden. No frames are saved here: the movie holds picture and audio, and
## each clip prints "VMCLIP <weapon> <clip> <first movie frame> <frames>" for gs-game's gs_game_viewmodel_shot.sh to cut.
##   tools/viewmodel_capture.sh [--only a,b]

var _movie_frame := 0
var _clip_first := 0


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


func _fp_animation(a: String, me, id: StringName, def: GSWeaponDef, wdir: String, other_slot: int) -> Dictionary:
	var res: Dictionary = await super(a, me, id, def, wdir, other_slot)
	if str(res.get("status", "")) != "ok":
		print("VMSKIP %s %s %s: %s" % [id, a, res.get("status", ""), res.get("why", "")])
	return res


func _clear_dir(_d: String) -> void:
	_clip_first = _movie_frame


func _save_frame(_d: String, _i: int, _vp: Viewport = null) -> void:
	await process_frame
	await RenderingServer.frame_post_draw


func _finish_clip(wdir: String, key: String, _count: int) -> void:
	print("VMCLIP %s %s %d %d" % [wdir.get_file(), key.trim_prefix("fp_"), _clip_first, _movie_frame - _clip_first])

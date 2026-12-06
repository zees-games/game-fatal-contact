extends RefCounted
## The animation review's movement clips that need more than held keys (tools/anim_review.gd, docs/anim-review.md).
##
## The unarmed clips lower the weapon at once (GSWeaponArsenal.empty_hand), so the first-person arms are the bare fists
## (gs-player-char API 79: the guard, and the pump while sprinting) and the outside views show the figure's unarmed run.
##
## The wall-run clips: a lab wall is raised beside the
## clearest axis-aligned way out, the player sprints along it and jumps, and FC's auto wall run (fc_player_tunables.gd: touching a
## wall in the air at 5 m/s or more starts it) carries it along the wall for the rest of the run. The figure's wall-run
## pose (gs-player-char API 81: the lean into the wall, the wall-side hand to it) is what the outside views show.

## Clip name -> the strafe key toward the wall, held in the air so the run keeps its contact.
const ANIMS := {"avatar_wallrun_left": &"gs_fps_left", "avatar_wallrun_right": &"gs_fps_right"}
## Clip name -> the keys held through the whole unarmed clip.
const UNARMED := {"unarmed_stand": [], "unarmed_walk": [&"gs_fps_forward", &"gs_fps_walk"],
	"unarmed_run": [&"gs_fps_forward", &"gs_fps_sprint"]}
const RUN_KEYS: Array[StringName] = [&"gs_fps_forward", &"gs_fps_sprint"]
## The wall: thickness, height and length (metres). It starts this far behind the player and stands from 1 m under its feet.
const WALL_SIZE := Vector3(0.4, 6.0, 26.0)
const WALL_BEHIND := 2.0
## Metres the outside cameras move further from the wall than their usual offset, so the wall and the runner both show.
const OPEN_SIDE_M := 0.8
## The player's centre to the wall's face (metres): inside the motor's wall reach (0.25) beyond the hull, as
## examples/wall_route_driver.gd runs; at 0.6 the air probe never touches the wall and no run starts.
static var gap := 0.5
## Frames (at 30 fps, lab._f) of each moving clip: the sprint leaves the lab room soon after, and the frames would be the
## room's backdrop. The wall run ends before the opponent view (4 m ahead) passes the room's far wall, about frame 46 at 60 fps.
const RUN_FRAMES := {"unarmed_run": 40, "avatar_wallrun_left": 22, "avatar_wallrun_right": 22}
## Seconds of sprint before the clip's first frame, so the run-up reaches the sprint speed.
static var run_up := 0.6


## Whether clip [param a] is one of these.
static func handles(a: String) -> bool:
	return ANIMS.has(a) or UNARMED.has(a)


## Plays clip [param a] on [param lab] (the anim review) with weapon [param id] (put down for an unarmed clip).
static func clip(lab, a: String, me, id: StringName, def: GSWeaponDef, wdir: String) -> Dictionary:
	if UNARMED.has(a):
		return await _unarmed(lab, a, me, id, def, wdir)
	return await _wall_run(lab, a, me, id, def, wdir)


## An unarmed clip: the weapon is put down, the clip's keys held from 0.3 s before its first frame along the clearest way
## out, and the weapon drawn again after. A clip that drew a weapon on the way, or a moving clip that did not move, is missing.
static func _unarmed(lab, a: String, me, id: StringName, def: GSWeaponDef, wdir: String) -> Dictionary:
	var res := {"status": "ok"}
	await lab._ensure_in_hand(me, id, def)
	if not me.arsenal.empty_hand():
		return {"status": "missing", "why": "the arsenal would not empty the hand"}
	await lab._wait(0.8)
	var start: Vector3 = me.controller.state.position
	var sampler: Object = lab.client.get("_sampler")
	var yaw_was := float(sampler.get(&"yaw")) if sampler != null else 0.0
	var pitch_was := float(sampler.get(&"pitch")) if sampler != null else 0.0
	var keys: Array = UNARMED[a]
	if sampler != null and not keys.is_empty():
		sampler.call(&"look_at_angles", lab._clear_yaw(me, start, yaw_was), pitch_was)
		await lab._wait(0.1)
	for k: StringName in keys:
		Input.action_press(k)
	await lab._wait(0.3)
	var armed := [0]
	await lab._clip(wdir, "fp_" + a, lab._f(RUN_FRAMES.get(a, 72)), func(_i: int) -> void:
		if me.arsenal.current_def() != null:
			armed[0] += 1, res)
	for k: StringName in keys:
		Input.action_release(k)
	var moved := (me.controller.state.position as Vector3).distance_to(start)
	if armed[0] > 0:
		res = {"status": "missing", "why": "a weapon was in hand on %d frames" % armed[0]}
	elif not keys.is_empty() and moved < 0.5:
		res = {"status": "missing", "why": "the movement keys moved the player %.2f m" % moved}
	me.controller.state.position = start
	if sampler != null:
		sampler.call(&"look_at_angles", yaw_was, pitch_was)
	var _drawn: bool = me.arsenal.equip(def.slot)
	await lab._wait(1.4)
	return res


## A wall-run clip with empty hands (weapon [param id] put down, drawn again after). The result's "wall_run_frames" counts the frames drawn while running on
## the wall; none is a missing clip.
static func _wall_run(lab, a: String, me, id: StringName, def: GSWeaponDef, wdir: String) -> Dictionary:
	var res := {"status": "ok", "wall_run_frames": 0}
	await lab._ensure_in_hand(me, id, def)
	# Empty hands, so the wall-side hand is free to reach for the wall (FC's gun hand is the left: a left run held the
	# weapon in it, and the judge read the pose as a knife held sideways at the hip).
	if not me.arsenal.empty_hand():
		return {"status": "missing", "why": "the arsenal would not empty the hand"}
	await lab._wait(0.8)
	var start: Vector3 = me.controller.state.position
	var sampler: Object = lab.client.get("_sampler")
	var yaw_was := float(sampler.get(&"yaw")) if sampler != null else 0.0
	var pitch_was := float(sampler.get(&"pitch")) if sampler != null else 0.0
	# The movement body's boxes are axis-aligned, so the run goes along an axis.
	var yaw := snappedf(float(lab._clear_yaw(me, start, yaw_was)), 90.0)
	var side := -1.0 if a == "avatar_wallrun_left" else 1.0
	var solid := _flat_body(me)
	if solid == null:
		return {"status": "missing", "why": "the player's movement body is not a GSFpsFlatBody, so no wall can be added"}
	var box := _wall_box(start, yaw, side)
	solid.add_box(box)
	var wall := _draw_wall(lab.root, box)
	var views: GSGameVisualQaViews = lab._views
	var behind_was := views.behind_offset if views != null else Vector3.ZERO
	var opp_was := views.opponent_offset if views != null else Vector3.ZERO
	if views != null:
		views.behind_offset = _open_side(views.behind_offset, side)
		views.opponent_offset = _open_side(views.opponent_offset, side)
	if sampler != null:
		sampler.call(&"look_at_angles", yaw, 0.0)
	await lab._wait(0.2)
	for k in RUN_KEYS:
		Input.action_press(k)
	await lab._wait(run_up)
	var toward: StringName = ANIMS[a]
	var jump_at: int = lab._f(4)
	var release_at: int = lab._f(7)
	await lab._clip(wdir, "fp_" + a, lab._f(RUN_FRAMES[a]), func(i: int) -> void:
		if i == jump_at:
			Input.action_press(&"gs_fps_jump")
			Input.action_press(toward)
		elif i == release_at:
			Input.action_release(&"gs_fps_jump")
		if me.controller.state.is_wall_running():
			res["wall_run_frames"] = int(res["wall_run_frames"]) + 1, res)
	for k in RUN_KEYS:
		Input.action_release(k)
	Input.action_release(toward)
	Input.action_release(&"gs_fps_jump")
	print("ANIMREVIEW %s: %d frames on the wall" % [a, int(res["wall_run_frames"])])
	if int(res["wall_run_frames"]) == 0:
		res = {"status": "missing", "why": "the sprint and jump beside the lab wall never started a wall run"}
	wall.queue_free()
	solid.boxes.erase(box)
	solid.invalidate_native()
	if views != null:
		views.behind_offset = behind_was
		views.opponent_offset = opp_was
	me.controller.state.position = start
	if sampler != null:
		sampler.call(&"look_at_angles", yaw_was, pitch_was)
	var _drawn: bool = me.arsenal.equip(def.slot)
	await lab._wait(1.4)
	return res


## An outside camera's offset (subject frame, x right) moved to the side away from the wall on [param side] and out past
## the run's lean: on the wall's side the behind-right camera stood inside the wall and drew only its face, and the
## opponent's stood at its face and lost the runner once the run ended.
static func _open_side(offset: Vector3, side: float) -> Vector3:
	return Vector3(-side * (absf(offset.x) + OPEN_SIDE_M), offset.y, offset.z)


## The flat (box list) world under the player's movement body: the client predicts with the server's collision, never
## physics of its own (CLAUDE.md, netcode), so a lab wall has to be a box in it to stop and carry the player.
static func _flat_body(me) -> GSFpsFlatBody:
	var body: Variant = me.controller.get(&"flat_body")
	if body is GSFpsHullBody:
		body = (body as GSFpsHullBody).inner
	return body as GSFpsFlatBody if body is GSFpsFlatBody else null


## The wall's box along heading [param yaw] (degrees, a multiple of 90) on [param side] (-1 left, 1 right) of [param at].
static func _wall_box(at: Vector3, yaw: float, side: float) -> AABB:
	var forward := Vector3(-sin(deg_to_rad(yaw)), 0.0, -cos(deg_to_rad(yaw))).round()
	var right := forward.cross(Vector3.UP)
	var centre := at + right * side * (gap + WALL_SIZE.x * 0.5) + forward * (WALL_SIZE.z * 0.5 - WALL_BEHIND)
	centre.y = at.y - 1.0 + WALL_SIZE.y * 0.5
	var size := (right * WALL_SIZE.x + forward * WALL_SIZE.z).abs() + Vector3(0.0, WALL_SIZE.y, 0.0)
	return AABB(centre - size * 0.5, size)


## The wall drawn where [param box] stands, lit like the lab room.
static func _draw_wall(parent: Node, box: AABB) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var cube := BoxMesh.new()
	cube.size = box.size
	mesh.mesh = cube
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.34, 0.31)
	mat.roughness = 0.9
	mesh.material_override = mat
	parent.add_child(mesh)
	mesh.global_position = box.get_center()
	return mesh

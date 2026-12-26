extends RefCounted
## The jet's half of tools/vehicle_play.gd: the clear way in to a strip, and the landing. `h` is that harness.

const FcBspMap := preload("../maps/fc_bsp_map.gd")
## The approach: its slope (radians), its speed and how far out it starts.
const GLIDE := 0.105
const APPROACH_MPS := 45.0
const APPROACH_M := 220.0

## The harness's runway: {at, yaw, run}.
var strip := {}


## Whether the glide path to a strip that starts at `at` and runs along `dir` meets nothing.
func clear_in(h: Object, at: Vector3, dir: Vector3) -> bool:
	var touch := at + dir * 8.0
	return _blocked(h, touch, dir) == null


## What stands in the glide path into `touch`, looked at from the ground out, or null. Aircraft pass the sky walls.
func _blocked(h: Object, touch: Vector3, dir: Vector3) -> Variant:
	var low := touch + Vector3.UP * 1.5
	var from := touch - dir * APPROACH_M + Vector3.UP * (APPROACH_M * tan(GLIDE) + 1.5)
	var hit: Dictionary = h._ray(low, from)
	if hit.is_empty() or FcBspMap.on_sky(h.root.world_3d.direct_space_state, hit.position, from - low):
		return null
	return hit.position


## The runway's end with a clear way in: {touch, yaw, run}, the touchdown point just past the threshold.
func _approach(h: Object) -> Dictionary:
	var a := deg_to_rad(float(strip.yaw))
	var dir := Vector3(-sin(a), 0.0, -cos(a))
	var run := float(strip.run)
	var out := {}
	for end: Array in [[strip.at, dir, a], [strip.at + dir * run, -dir, a + PI]]:
		var touch: Vector3 = end[0] + end[1] * 8.0
		var hit: Variant = _blocked(h, touch, end[1])
		print("jet approach heading %.0f: %s" % [rad_to_deg(end[2]), "clear" if hit == null else "blocked at %s" % hit])
		if out.is_empty() and hit == null:
			out = {"touch": touch, "dir": end[1], "yaw": end[2], "run": run - 8.0}
	return out


## Put on final approach and flown down it: touchdown, rollout and stop on the map's own ground. The circuit back is
## not flown: the jet is placed on the glide path, and the pilot's look and throttle do the rest.
func land(h: Object) -> void:
	var v: Object = h._vehicle("jet")
	if v == null or h.veh.vehicle_of_player(h.me.player_id) != v:
		await h._wait(6.0)
		v = await h._board("jet")
	var way := _approach(h)
	if v == null or not h._check(not way.is_empty(), "a clear approach to the runway"):
		return
	var sampler = h.client.get("_sampler")
	var hz := Engine.physics_ticks_per_second
	var dir: Vector3 = way.dir
	var right := dir.cross(Vector3.UP)
	var touch: Vector3 = way.touch
	# The jet's origin over the ground as it was parked.
	var rest := 1.27
	var start := touch - dir * APPROACH_M + Vector3.UP * (rest + APPROACH_M * tan(GLIDE))
	var whole: float = v.health
	v.node.global_transform = Transform3D(Basis(Vector3.UP, way.yaw) * Basis(Vector3.RIGHT, 0.06), start)
	v.node.linear_velocity = (dir - Vector3.UP * tan(GLIDE)).normalized() * APPROACH_MPS
	v.node.angular_velocity = Vector3.ZERO
	v.node.reset_physics_interpolation()
	sampler.look_at_angles(way.yaw, 0.06)
	var down_at := NAN
	var sink := 0.0
	var seen := [start, Vector3.ZERO]
	for i in hz * 40:
		await h.physics_frame
		if v.node == null or not v.is_alive():
			h._died(seen)
			break
		var at: Vector3 = v.position()
		var vel: Vector3 = v.node.linear_velocity
		seen = [at, vel]
		var along := (at - touch).dot(dir)
		var height := at.y - touch.y - rest
		var speed := maxf(vel.length(), 1.0)
		if is_nan(down_at) and height < 0.3:
			down_at = along
			print("jet touchdown %.0f m past the point at %.1f m/s, sink %.1f, up.y %.2f" % [along, speed, sink, v.node.global_basis.y.y])
		var yaw: float = way.yaw + clampf((at - touch).dot(right) * 0.004, -0.1, 0.1)
		var lever: float = v.chassis.lever()
		var wanted := 0.0
		if is_nan(down_at):
			sink = vel.y
			var want := clampf(-speed * tan(GLIDE) + (maxf(0.0, -along * tan(GLIDE)) - height) * 0.8, -7.0, 3.0)
			if height < 4.0:
				want = maxf(want, -2.5)
			# The wing's angle for level weight at this speed (stall 35 m/s at 17 degrees).
			var alpha := (1.485 * pow(35.0 / speed, 2.0) - 0.15) / 4.5
			sampler.look_at_angles(yaw, clampf(asin(clampf(want / speed, -0.5, 0.5)) + alpha + (want - vel.y) * 0.02, -0.17, 0.3))
			wanted = clampf(0.07 + (APPROACH_MPS - speed) * 0.03, 0.0, 1.0)
		else:
			sampler.look_at_angles(yaw, 0.0)
		if lever < wanted - 0.02:
			Input.action_press(&"gs_fps_forward")
			Input.action_release(&"gs_fps_back")
		elif lever > wanted + 0.02 or not is_nan(down_at):
			Input.action_press(&"gs_fps_back")
			Input.action_release(&"gs_fps_forward")
		else:
			Input.action_release(&"gs_fps_forward")
			Input.action_release(&"gs_fps_back")
		if i % hz == 0:
			print("jet approach %d along %.0f height %.1f speed %.1f vy %.1f lever %.2f" % [i / hz, along, height, speed, vel.y, lever])
		if not is_nan(down_at) and vel.length() < 0.5:
			break
		if along > float(way.run) + 30.0:
			break
	Input.action_release(&"gs_fps_forward")
	Input.action_release(&"gs_fps_back")
	await h._wait(1.0)
	if not (v.node != null and v.is_alive()):
		h._check(false, "jet landed on the map: destroyed")
		return
	var stopped: float = (v.position() - touch).dot(dir)
	h._check(not is_nan(down_at) and stopped < float(way.run) and v.node.linear_velocity.length() < 0.6 and v.node.global_basis.y.y > 0.95 and v.health >= whole,
		"jet landed on the map: touched down at %.0f m, stopped at %.0f of %.0f m, up.y %.2f, %.1f m/s, sink %.1f, health %.0f of %.0f" % [
		down_at, stopped, float(way.run), v.node.global_basis.y.y, v.node.linear_velocity.length(), sink, v.health, whole])
	await h._outside("jet_landed", v.position(), 16.0, 4.0)


## The strip the jet flies from: --jet-pad <id> takes the map's own pad, else the best a search finds.
func choose_strip(h: Object) -> Dictionary:
	var at := OS.get_cmdline_user_args().find("--jet-pad")
	return h._runway() if at < 0 else _pad_strip(h, str(OS.get_cmdline_user_args()[at + 1]))


## The strip a jet parked on the map's own pad `id` has in front of it.
func _pad_strip(h: Object, id: String) -> Dictionary:
	var world := str(load("res://game/fc_map_edit.gd").pads_doc(h.game))
	for pad: Dictionary in h.veh.pads.get_script().read_world(world):
		if str(pad.get("id", "")) != id:
			continue
		var p: Array = pad.pos
		var from := Vector3(float(p[0]), float(p[1]), float(p[2]))
		var yaw := float(pad.get("yaw", 0.0))
		var a := deg_to_rad(yaw)
		var run: float = h._run_of(from, Vector3(-sin(a), 0.0, -cos(a)), 500.0)
		print("jet pad %s at %s yaw %.0f: %.0f m of clear ground ahead" % [id, from, yaw, run])
		return {"at": from, "yaw": yaw, "run": run}
	return {}

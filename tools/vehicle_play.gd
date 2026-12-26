extends SceneTree

## A real match with vehicles: pads for all six kinds on a map with open ground and water, then each is boarded,
## driven or flown, its guns fired from every seat, left, destroyed and respawned, and last the bots get them.
## `gs-bootstrap/tools/gpu.sh shot . xvfb-run -a godot --path . --audio-driver Dummy --resolution 1280x720 --script tools/vehicle_play.gd -- --map omaha-v2 [--only tank]` writes screenshots/vehicle_play/. `--textures` stops after the per-tier and rear frames. Every step prints a `PLAY ok|FAIL` line;
## exit 1 on any FAIL.

const FcPresentation := preload("../game/fc_presentation.gd")
const FcBindings := preload("../game/fc_bindings.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const OUT_DIR := "res://screenshots/vehicle_play"
const IDS := ["tank", "humvee", "jet", "gunboat", "motorcycle", "heli"]
const Jet := preload("vehicle_play_jet.gd")

var client: Node = null
var game = null
var me = null
var veh = null
var _map := "omaha-v2"
var _cam: Camera3D = null
var _hold := false
var _fails := 0
var _jet := Jet.new()


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--map")
	if at >= 0 and at + 1 < args.size():
		_map = args[at + 1]
	var _scratch := FcPresentation.use_scratch_settings("vehicle_play")
	client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	var bots := args.find("--bots")
	client.set("offline_bots", 3 if bots < 0 else int(args[bots + 1]))
	root.add_child(client)
	RenderingServer.frame_pre_draw.connect(_claim_camera)
	_run.call_deferred()


## Claimed just before the draw: the player re-claims the viewport in its own frame, which
## runs after a SceneTree's `_process`, so claiming there films the player's view.
func _claim_camera() -> void:
	if _hold and _cam != null and not _cam.current:
		_cam.current = true


func _check(ok: bool, what: String) -> bool:
	print("PLAY %s %s" % ["ok" if ok else "FAIL", what])
	if not ok:
		_fails += 1
	return ok


func _wait(sec: float) -> void:
	await create_timer(sec, true, false, true).timeout


func _grab(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(ProjectSettings.globalize_path("%s/%s.png" % [OUT_DIR, name]))
	print("wrote %s/%s.png" % [OUT_DIR, name])


## A frame from outside, `back` metres off and `up` above, looking at `at`.
func _outside(name: String, at: Vector3, back: float = 11.0, up: float = 4.0) -> void:
	# The side with the longest clear line, or the frame is of the wall next to the vehicle.
	var best := at + Vector3(back * 0.7, up, back * 0.7)
	var clear := 0.0
	for n in 8:
		var a := n * TAU / 8.0 + TAU / 16.0
		var want := at + Vector3(sin(a) * back, up, cos(a) * back)
		var hit := _ray(at + Vector3.UP * 3.0, want)
		var free: float = back if hit.is_empty() else (hit.position as Vector3).distance_to(at)
		if free > clear:
			clear = free
			best = want if hit.is_empty() else (at + Vector3.UP * 3.0).lerp(hit.position, 0.85)
	_cam.global_position = best
	_cam.look_at(at + Vector3.UP, Vector3.UP)
	_hold = true
	_cam.current = true
	await _grab(name)
	_hold = false
	if me.camera != null:
		me.camera.current = true


func _event(action: StringName) -> void:
	for down in [true, false]:
		var e := InputEventAction.new()
		e.action = action
		e.pressed = down
		Input.parse_input_event(e)
		await _wait(0.1)


func _press(actions: Array, sec: float) -> void:
	for a: StringName in actions:
		Input.action_press(a)
	await _wait(sec)
	for a: StringName in actions:
		Input.action_release(a)


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	return root.world_3d.direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to))


## Level ground that is drawn: the floor of a map's sky box is solid too, and lies unseen under the terrain. A ray
## started above the box goes through its lid.
func _ground(x: float, z: float, from_y: float) -> Variant:
	var top := from_y
	for lid in 4:
		var hit := _ray(Vector3(x, top, z), Vector3(x, from_y - 80.0, z))
		if hit.is_empty():
			return null
		if FcBspMap.on_sky(root.world_3d.direct_space_state, hit.position, Vector3.DOWN):
			top = hit.position.y - 0.5
			continue
		return hit.position if hit.normal.y >= 0.93 else null
	return null


## Nothing overhead for 30 m, looked at from both ends: terrain is one-sided, and from under it a ray up meets nothing.
func _open_above(p: Vector3) -> bool:
	return _ray(p + Vector3.UP, p + Vector3.UP * 30.0).is_empty() and _ray(p + Vector3.UP * 30.0, p + Vector3.UP).is_empty()


## Metres of clear, level ground from `at` along `dir`.
func _run_of(at: Vector3, dir: Vector3, most: float) -> float:
	var last := at
	var d := 2.0
	while d <= most:
		var p: Variant = _ground(at.x + dir.x * d, at.z + dir.z * d, last.y + 3.0)
		if p == null or absf(p.y - last.y) > 0.6 or not is_nan(veh.water_surface(p.x, p.z)):
			break
		if not _ray(last + Vector3.UP * 1.3, p + Vector3.UP * 1.3).is_empty():
			break
		last = p
		d += 2.0
	return d - 2.0


## Level open spots near the map's spawns, the longest run first: {at, yaw, run, room}.
func _open_spots(strip: Dictionary) -> Array:
	var seen: Array = []
	for spawn: Transform3D in game.map.spawns:
		for ox in range(-24, 25, 12):
			for oz in range(-24, 25, 12):
				var p: Variant = _ground(spawn.origin.x + ox, spawn.origin.z + oz, spawn.origin.y + 3.0)
				if p == null or not is_nan(veh.water_surface(p.x, p.z)) or not _open_above(p):
					continue
				var room := 99.0
				var best := 0.0
				var yaw := 0.0
				for n in 8:
					var a := n * TAU / 8.0
					var run := _run_of(p, Vector3(-sin(a), 0.0, -cos(a)), 60.0)
					room = minf(room, run)
					if run > best:
						best = run
						yaw = rad_to_deg(a)
				# Nothing may be parked on the runway, or the jet's takeoff run ends in it.
				if room >= 4.0 and _off_strip(p, strip):
					seen.append({"at": p, "yaw": yaw, "run": best, "room": room})
	seen.sort_custom(func(a, b) -> bool: return a.run + a.room * 4.0 > b.run + b.room * 4.0)
	var out: Array = []
	for one: Dictionary in seen:
		if out.all(func(o) -> bool: return o.at.distance_to(one.at) > 16.0):
			out.append(one)
		if out.size() == 4:
			break
	return out


func _off_strip(p: Vector3, strip: Dictionary) -> bool:
	if strip.is_empty():
		return true
	var a := deg_to_rad(float(strip.yaw))
	var from: Vector3 = strip.at
	var to := from + Vector3(-sin(a), 0.0, -cos(a)) * float(strip.run)
	return Geometry3D.get_closest_point_to_segment(p, from, to).distance_to(p) > 14.0


## The longest straight strip with a clear way in, anywhere the spawns span and 150 m past it: a jet needs a few hundred
## metres, not a parking bay, and a large map's flat ground is rarely where people appear.
func _runway() -> Dictionary:
	var span := AABB(game.map.spawns[0].origin, Vector3.ZERO)
	for spawn: Transform3D in game.map.spawns:
		span = span.expand(spawn.origin)
	span = span.grow(150.0)
	var best := {}
	var level := 0
	var longest := 0.0
	var x := span.position.x
	while x <= span.end.x:
		var z := span.position.z
		while z <= span.end.z:
			var p: Variant = _ground(x, z, span.end.y - 110.0)
			z += 24.0
			if p == null or not is_nan(veh.water_surface(p.x, p.z)) or not _open_above(p):
				continue
			level += 1
			for n in 16:
				var a := n * TAU / 16.0
				var dir := Vector3(-sin(a), 0.0, -cos(a))
				var run := _run_of(p, dir, 500.0)
				longest = maxf(longest, run)
				if run > float(best.get("run", 0.0)) and (_jet.clear_in(self, p, dir) or _jet.clear_in(self, p + dir * run, -dir)):
					best = {"at": p, "yaw": rad_to_deg(a), "run": run}
		x += 24.0
	print("runway search: %d level points in %s, longest strip %.0f m" % [level, span, longest])
	return best


## The strip a jet parked on the map's own pad `id` has in front of it.
func _pad_strip(id: String) -> Dictionary:
	var world := str(load("res://game/fc_map_edit.gd").pads_doc(game))
	for pad: Dictionary in veh.pads.get_script().read_world(world):
		if str(pad.get("id", "")) != id:
			continue
		var p: Array = pad.pos
		var at := Vector3(float(p[0]), float(p[1]), float(p[2]))
		var yaw := float(pad.get("yaw", 0.0))
		var a := deg_to_rad(yaw)
		var run := _run_of(at, Vector3(-sin(a), 0.0, -cos(a)), 500.0)
		print("jet pad %s at %s yaw %.0f: %.0f m of clear ground ahead" % [id, at, yaw, run])
		return {"at": at, "yaw": yaw, "run": run}
	return {}


## Lifts off with a bot at the door gun, is looked at from outside, and settles back.
func _fly_heli(v: Object) -> void:
	var mate := 0
	for pid in game.player_ids():
		if pid != me.player_id:
			mate = pid
			break
	var bot = game.player_for(mate)
	if bot != null:
		veh.board(bot, v, &"gunner")
	var start: Vector3 = v.position()
	# By the simulation's clock: the rotor spools for over 3 s, and a slow frame drops the ticks it owes.
	var hz := Engine.physics_ticks_per_second
	Input.action_press(&"gs_fps_forward")
	for i in hz * 15:
		await physics_frame
		if v.node == null or not v.is_alive() or v.position().y > start.y + 8.0:
			break
		if i % hz == 0:
			print("heli t %d rotor %.2f height %.2f sink %.2f at %s" % [i / hz, v.chassis.rotor(), v.position().y - start.y, v.node.linear_velocity.y, v.position()])
	Input.action_release(&"gs_fps_forward")
	await _wait(2.0)
	if not _check(v.node != null and v.is_alive() and v.position().y > start.y + 5.0, "heli lifted %.1f m, rotor %.2f" % [v.position().y - start.y, v.chassis.rotor()]):
		return
	await _grab("heli_hover_third")
	# Level with the cabin and off each side, so the open door and whoever sits in it show.
	for side: float in [-1.0, 1.0]:
		var basis: Basis = v.node.global_basis.orthonormalized()
		_cam.global_position = v.position() + basis.x * side * 7.0 + Vector3.UP * 1.5
		_cam.look_at(v.position() + Vector3.UP, Vector3.UP)
		_hold = true
		_cam.current = true
		await _grab("heli_door_%s" % ("left" if side < 0.0 else "right"))
		_hold = false
		if me.camera != null:
			me.camera.current = true
	# S held all the way down onto the map's own ground: upright, still, near the height it left and not hurt by it.
	var whole: float = v.health
	var high: float = v.position().y
	var fastest := 0.0
	Input.action_press(&"gs_fps_back")
	for i in hz * 25:
		await physics_frame
		if v.node == null or not v.is_alive():
			break
		fastest = minf(fastest, v.node.linear_velocity.y)
		if v.position().y < start.y + 1.0 and v.node.linear_velocity.length() < 0.2:
			break
	Input.action_release(&"gs_fps_back")
	await _wait(1.0)
	var alive: bool = v.node != null and v.is_alive()
	_check(alive and absf(v.position().y - start.y) < 1.5 and v.node.global_basis.y.y > 0.95 and v.node.linear_velocity.length() < 0.3 and v.health >= whole,
		"heli landed on the map: %s" % ("from %.1f m to %.1f m off its pad's height, up.y %.2f, %.2f m/s, fastest sink %.1f, health %.0f of %.0f" % [
			high - start.y, v.position().y - start.y, v.node.global_basis.y.y, v.node.linear_velocity.length(), fastest, v.health, whole] if alive else "destroyed"))
	await _grab("heli_landed")
	if bot != null and veh.vehicle_of_player(mate) == v:
		veh.spawner.ride.exit(v, StringName(str(mate)))


## Throttle open, pull once it is fast enough, climb, then roll: what a pilot does with W and the mouse.
func _fly(v: Object) -> void:
	var sampler = client.get("_sampler")
	var start: Vector3 = v.position()
	var hz := Engine.physics_ticks_per_second
	var lifted := -1.0
	var top := 0.0
	var seen := [start, Vector3.ZERO]
	Input.action_press(&"gs_fps_forward")
	for i in hz * 30:
		await physics_frame
		if v.node == null or not v.is_alive():
			_died(seen)
			break
		var at: Vector3 = v.position()
		seen = [at, v.node.linear_velocity]
		var up := rad_to_deg(asin(clampf(-v.node.global_basis.z.y, -1.0, 1.0)))
		if v.speed() > 38.0 and up < 12.0:
			sampler.look_at_angles(sampler.yaw, sampler.pitch + 0.2)
		top = maxf(top, at.y - start.y)
		if lifted < 0.0 and at.y - start.y > 4.0:
			lifted = Vector2(at.x - start.x, at.z - start.z).length()
		if i % hz == 0:
			print("jet t %d speed %.1f height %.1f nose %.1f up.y %.2f run %.0f" % [i / hz, v.speed(), at.y - start.y, up,
				v.node.global_basis.y.y, Vector2(at.x - start.x, at.z - start.z).length()])
			if i / hz in [3, 7, 11]:
				await _grab("jet_takeoff_%d" % (i / hz))
		if top > 60.0:
			break
	_check(lifted >= 0.0 and top > 30.0, "jet took off after %.0f m and climbed %.0f m" % [lifted, top])
	if await _cruise(v, start):
		var heading: float = v.node.global_basis.get_euler().y
		var bank := 0.0
		for i in hz * 2:
			await physics_frame
			sampler.look_at_angles(sampler.yaw - 0.15, sampler.pitch)
			if v.node == null or not v.is_alive():
				break
			bank = maxf(bank, rad_to_deg(acos(clampf(v.node.global_basis.y.y, -1.0, 1.0))))
		await _grab("jet_bank")
		if v.node == null or not v.is_alive():
			_check(false, "jet lost while rolling, at %.0f degrees" % bank)
		else:
			_check(bank > 25.0, "jet rolled to %.0f degrees, heading moved %.0f" % [bank,
				absf(rad_to_deg(angle_difference(heading, v.node.global_basis.get_euler().y)))])
			await _outside("jet_in_flight", v.position(), 14.0, 3.0)
	Input.action_release(&"gs_fps_forward")


## Where a lost jet was, how fast, and what stands in its way there.
func _died(seen: Array) -> void:
	var at: Vector3 = seen[0]
	var velocity: Vector3 = seen[1]
	var ray := PhysicsRayQueryParameters3D.create(at, at + velocity.normalized() * 30.0)
	var hit: Dictionary = root.world_3d.direct_space_state.intersect_ray(ray)
	print("jet lost at %s velocity %s, ahead %s %s" % [at, velocity, hit.get("position", "nothing"),
		(hit.collider as Node).get_path() if hit.has("collider") else ""])


## Level off after the climb and stay up: a jet that dies here has not flown, and the line says where.
func _cruise(v: Object, start: Vector3) -> bool:
	var sampler = client.get("_sampler")
	var hz := Engine.physics_ticks_per_second
	var last := start
	var speed := 0.0
	for i in hz * 10:
		await physics_frame
		if v.node == null or not v.is_alive():
			break
		last = v.position()
		speed = v.speed()
		var nose := rad_to_deg(asin(clampf(-v.node.global_basis.z.y, -1.0, 1.0)))
		sampler.look_at_angles(sampler.yaw, sampler.pitch + clampf((4.0 - nose) * 0.02, -0.2, 0.2))
		if i % hz == 0:
			print("jet cruise %d speed %.1f height %.1f nose %.1f at %s" % [i / hz, speed, last.y - start.y, nose, last])
	var alive: bool = v.node != null and v.is_alive()
	_check(alive and last.y - start.y > 15.0, "jet stays up for 10 s (%s at %s, %.0f m/s, %.0f m above the runway)" % [
		"flying" if alive else "destroyed", last, speed, last.y - start.y])
	return alive


## Deep water with the most room: {at, yaw, run}, the yaw down the longest clear stretch, or null.
func _boat_spot() -> Variant:
	var boxes: Array = game.map.mechanics.water.duplicate() if game.map.mechanics != null else []
	var best := {}
	var score := 0.0
	for box: AABB in boxes:
		for fx: float in [0.5, 0.3, 0.7, 0.15, 0.85]:
			for fz: float in [0.5, 0.3, 0.7, 0.15, 0.85]:
				var x := box.position.x + box.size.x * fx
				var z := box.position.z + box.size.z * fz
				var top: float = box.end.y
				var at := Vector3(x, top + 0.6, z)
				if not _ray(Vector3(x, top + 5.0, z), Vector3(x, top - 1.0, z)).is_empty():
					continue
				var room := 40.0
				var run := 0.0
				var yaw := 0.0
				for n in 16:
					var a := n * TAU / 16.0
					var clear := _water_run(at, Vector3(-sin(a), 0.0, -cos(a)))
					room = minf(room, clear)
					if clear > run:
						run = clear
						yaw = rad_to_deg(a)
				# Open water: room for a boat to turn, or its turn is measured against a bank.
				if room * 3.0 + run > score:
					score = room * 3.0 + run
					best = {"at": at, "yaw": yaw, "run": run, "room": room}
	return best if not best.is_empty() else null


## Metres of water from `at` along `dir` with nothing to hit, above the surface or under the keel.
func _water_run(at: Vector3, dir: Vector3) -> float:
	var d := 0.0
	while d < 150.0:
		var next := at + dir * (d + 3.0)
		if is_nan(veh.water_surface(next.x, next.z)):
			break
		if not _ray(at + dir * d, next).is_empty() or not _ray(at + dir * d + Vector3.DOWN, next + Vector3.DOWN).is_empty():
			break
		d += 3.0
	return d


func _place(at: Vector3, yaw: float) -> void:
	me.controller.teleport(at, yaw, 0.0)
	client.get("_sampler").look_at_angles(yaw, 0.0)


func _vehicle(id: String) -> Object:
	for v: Object in veh.all_vehicles():
		if String(v.def.id) == id and v.is_alive() and v.node != null:
			return v
	return null


func _ammo(v: Object) -> int:
	var m: Object = veh.mounts.get(v.instance_id)
	var total := 0
	if m != null:
		for mount: Dictionary in v.def.meta.get("mounts", []):
			total += m.ammo(StringName(str(mount.get("id", ""))))
	return total


func _mount_ammo(v: Object) -> String:
	var m: Object = veh.mounts.get(v.instance_id)
	var out := PackedStringArray()
	if m != null:
		for mount: Dictionary in v.def.meta.get("mounts", []):
			out.append("%s=%d" % [mount.get("id"), m.ammo(StringName(str(mount.get("id", ""))))])
	return " ".join(out)


func _board(id: String) -> Object:
	var v := _vehicle(id)
	if not _check(v != null, "%s spawned" % id):
		return null
	var side: Vector3 = v.node.global_basis.x
	side.y = 0.0
	for d: float in [2.2, 3.0, 3.8]:
		_place(v.position() + side.normalized() * d + Vector3.UP * 0.6, rad_to_deg(v.node.global_basis.get_euler().y))
		await _wait(0.3)
		await _event(FcBindings.VEHICLE)
		await _wait(0.4)
		if veh.vehicle_of_player(me.player_id) == v:
			_check(true, "%s entered from %.1f m beside it" % [id, d])
			return v
	_check(false, "%s cannot be entered (player %s, vehicle %s)" % [id, me.position, v.position()])
	return null


func _seat_of(v: Object) -> String:
	return String(v.seat_of(StringName(str(me.player_id))))


func _drive(id: String, v: Object) -> void:
	var start: Vector3 = v.position()
	if id == "gunboat":
		# First, from the pad in open water, before the straight run can carry it to a bank.
		await _press([&"gs_fps_forward"], 2.0)
		var heading: float = v.node.global_basis.get_euler().y
		await _press([&"gs_fps_forward", &"gs_fps_right"], 3.0)
		_check(absf(rad_to_deg(angle_difference(heading, v.node.global_basis.get_euler().y))) > 20.0, "gunboat on open water turned %.0f degrees in 3 s at %.1f m/s, afloat on %s" % [
			absf(rad_to_deg(angle_difference(heading, v.node.global_basis.get_euler().y))), v.speed(), not is_nan(veh.water_surface(v.position().x, v.position().z))])
		start = v.position()
	Input.action_press(&"gs_fps_forward")
	var high: float = start.y
	for i in 24:
		await _wait(0.25)
		high = maxf(high, v.position().y)
		if i == 8 or i == 20:
			await _grab("%s_drive_%d" % [id, i])
	Input.action_release(&"gs_fps_forward")
	var moved: float = start.distance_to(v.position())
	_check(moved > 5.0, "%s drove %.1f m in 6 s, speed %.1f, rose %.1f m, up.y %.2f" % [id, moved, v.speed(), high - start.y, v.node.global_basis.y.y])
	await _outside("%s_after_drive" % id, v.position())
	if id != "gunboat":
		var yaw_was: float = v.node.global_basis.get_euler().y
		var speed_was: float = v.speed()
		await _press([&"gs_fps_forward", &"gs_fps_right"], 2.0)
		var turned := absf(rad_to_deg(angle_difference(yaw_was, v.node.global_basis.get_euler().y)))
		_check(turned > 10.0, "%s steered %.0f degrees in 2 s, speed %.1f -> %.1f" % [id, turned, speed_was, v.speed()])
	if id == "motorcycle":
		var lifted := 0.0
		Input.action_press(&"gs_fps_forward")
		Input.action_press(&"gs_fps_crouch")
		for i in 8:
			await _wait(0.25)
			lifted = maxf(lifted, rad_to_deg(v.node.global_basis.get_euler().x))
			if i == 4:
				await _outside("motorcycle_wheelie", v.position(), 5.0, 1.5)
		Input.action_release(&"gs_fps_forward")
		Input.action_release(&"gs_fps_crouch")
		_check(lifted > 15.0, "motorcycle wheelie pitched %.0f degrees" % lifted)
	await _wait(1.5)


func _shoot(id: String, v: Object, seat: String) -> void:
	var guns: int = v.def.meta.get("mounts", []).filter(func(m) -> bool: return str(m.get("seat", "")) == seat).size()
	if guns == 0:
		return
	for action: StringName in [FcBindings.FIRE, FcBindings.AIM]:
		if action == FcBindings.AIM and guns < 2:
			continue
		var before := _mount_ammo(v)
		var had := _ammo(v)
		Input.action_press(action)
		await _wait(0.12)
		await _grab("%s_%s_%s" % [id, seat, action])
		await _wait(0.8)
		Input.action_release(action)
		await _wait(0.2)
		_check(_ammo(v) < had, "%s %s %s fired: %s -> %s" % [id, seat, action, before, _mount_ammo(v)])


func _one(id: String) -> void:
	var v: Object = await _board(id)
	if v == null:
		return
	await _wait(1.0)
	await _grab("%s_third" % id)
	await _side("%s_side" % id, v)
	await _event(FcBindings.VIEW)
	await _wait(0.6)
	await _grab("%s_first" % id)
	await _event(FcBindings.VIEW)
	await _wait(0.3)
	var total: int = v.def.seats.size()
	var held: Array = [_seat_of(v)]
	await _shoot(id, v, _seat_of(v))
	# The helicopter and the jet fly last, so the seats and the exit are tried on the ground.
	if id != "heli" and id != "jet":
		await _drive(id, v)
	for i in total - 1:
		await _event(FcBindings.VEHICLE_SEAT)
		await _wait(0.5)
		if veh.vehicle_of_player(me.player_id) != v:
			break
		var seat := _seat_of(v)
		held.append(seat)
		await _grab("%s_seat_%s" % [id, seat])
		await _side("%s_seat_%s_side" % [id, seat], v)
		await _shoot(id, v, seat)
	var distinct := {}
	for s in held:
		distinct[s] = true
	_check(distinct.size() == total, "%s seats switched through: %s of %d" % [id, held, total])
	# A seat cannot be left above the hull's max_exit_speed (4 m/s): give it time to roll out.
	for i in 60:
		if v.speed() <= v.def.tuning().max_exit_speed:
			break
		await _wait(0.25)
	var seat_now: GSVehicleSeat = v.def.get_seat(StringName(_seat_of(v)))
	var may: GSResult = veh.spawner.ride.may_exit(v, v.def.tuning())
	var room: GSResult = veh.spawner.ride.find_exit_position(v, seat_now)
	print("%s speed at exit %.1f m/s, at %s up.y %.2f seat %s may %s room %s" % [id, v.speed(), v.position(), v.node.global_basis.y.y,
		_seat_of(v), "ok" if may.ok else may.error.message, "ok" if room.ok else room.error.message])
	await _event(FcBindings.VEHICLE)
	await _wait(1.0)
	_check(veh.vehicle_of_player(me.player_id) == null and me.is_alive(),
		"%s exited (seated %s, alive %s), player at %s (%.1f m off the hull)" % [id,
		veh.vehicle_of_player(me.player_id) != null, me.is_alive(), me.position, me.position.distance_to(v.position())])
	# Leaving a closed hull gives the body back vulnerable; the harness's player must outlive the wreck.
	me.health.invulnerable = true
	await _outside("%s_exit" % id, v.position(), 8.0, 3.0)
	var at: Vector3 = v.position()
	veh.spawner.destroy(v.instance_id)
	await _wait(0.25)
	await _outside("%s_destroyed" % id, at, 12.0, 5.0)
	await _wait(2.0)
	await _outside("%s_wreck" % id, at, 9.0, 4.0)
	await _wait(5.0)
	var again := _vehicle(id)
	_check(again != null, "%s respawned" % id)
	if again != null:
		await _outside("%s_respawned" % id, again.position())
	if id == "jet" and again != null:
		var back: Object = await _board(id)
		if back != null:
			await _fly(back)
		await _jet.land(self)
	if id == "heli" and again != null:
		var crewed: Object = await _board(id)
		if crewed != null:
			await _fly_heli(crewed)


func _bots_phase() -> void:
	game.vehicles.pads.set_enabled(false)
	await _wait(0.5)
	game.vehicles.pads.set_enabled(true)
	await _wait(3.0)
	var bots: Array = []
	for id in game.player_ids():
		if id != me.player_id:
			bots.append(id)
	var i := 0
	for id in bots:
		var bot = game.player_for(id)
		bot.remove_meta(&"bot_scripted")
		var v := _vehicle(["humvee", "tank", "motorcycle"][i % 3])
		if v != null:
			bot.controller.teleport(v.position() + v.node.global_basis.x * 3.0 + Vector3.UP, 0.0, 0.0)
		i += 1
	var starts := {}
	for v: Object in veh.all_vehicles():
		starts[v.instance_id] = v.position()
	var most := 0
	var moved := 0.0
	var fired := {}
	for n in 60:
		await _wait(0.5)
		var sitting := 0
		for id in bots:
			if veh.vehicle_of_player(id) != null:
				sitting += 1
		most = maxi(most, sitting)
		for v: Object in veh.all_vehicles():
			if v.occupants.size() > 0:
				moved = maxf(moved, v.position().distance_to(starts.get(v.instance_id, v.position())))
				if n % 12 == 6:
					await _outside("bots_%s_%d" % [v.def.id, n], v.position())
					var m: Object = veh.mounts.get(v.instance_id)
					if m != null:
						fired[String(v.def.id)] = _mount_ammo(v)
	_check(most > 0, "bots boarded: %d of %d at once" % [most, bots.size()])
	_check(moved > 5.0, "a bot drove %.1f m" % moved)
	print("bot-crewed ammo %s" % fired)


## The vehicle from both flanks in its own frame: where each body sits against the seat.
func _side(name: String, v: Object) -> void:
	var hull: Basis = v.node.global_basis.orthonormalized()
	var at: Vector3 = v.position() + hull.y * 0.4
	var back := 3.2 if v.def.id == &"motorcycle" else 8.0
	_hold = true
	_cam.current = true
	for side: int in [1, -1]:
		_cam.global_position = at + hull.x * (back * side) + Vector3.UP * 0.5
		_cam.look_at(at, Vector3.UP)
		await _grab("%s%s" % [name, "" if side > 0 else "_l"])
	_hold = false
	if me.camera != null:
		me.camera.current = true


## Every parked vehicle close up at all five tiers, then the setting itself: its steps must
## change what a vehicle already on the map wears.
func _tier_shots(only: String) -> void:
	var textures: GDScript = load("res://addons/gs_vehicle/client/gs_vehicle_textures.gd")
	var settings: Object = client.presentation.settings
	for v: Object in veh.all_vehicles():
		if only != "" and String(v.def.id) != only:
			continue
		for tier: String in textures.TIERS:
			textures.apply(v.node, v.def, tier)
			# The jet rests under the lip of the ground, which hides it from ahead.
			await _portrait("tier_%s_%s" % [v.def.id, tier], v.node, 3.9 if v.def.id == &"jet" else 0.75)
		await _portrait("rear_%s" % v.def.id, v.node, 3.9)
		textures.apply(v.node, v.def, textures.for_setting(settings.get_value(&"texture_quality")))
	var first: Object = _vehicle("tank" if only == "" else only)
	if first == null:
		return
	for step: int in [0, 3, 1, 2]:
		settings.set_value(&"texture_quality", step)
		await _wait(0.3)
		var want: String = textures.for_setting(step)
		var worn := _worn_tiers(first.node)
		_check(worn == [want], "texture_quality %d: %s wears %s, wanted %s" % [step, first.def.id, worn, want])


## The tier folders [param root]'s albedo textures come from.
func _worn_tiers(root_node: Node) -> Array:
	var found := {}
	for mesh: MeshInstance3D in root_node.find_children("*", "MeshInstance3D", true, false):
		for surface in (mesh.mesh.get_surface_count() if mesh.mesh != null else 0):
			var material := mesh.get_active_material(surface) as BaseMaterial3D
			if material != null and material.albedo_texture != null and material.albedo_texture.resource_path.contains("/textures/"):
				found[material.albedo_texture.resource_path.get_base_dir().get_file()] = true
	return found.keys()


## A frame that fills the screen with [param node], [param turn] radians round from its nose.
func _portrait(name: String, node: Node3D, turn: float) -> void:
	var box := AABB()
	var first := true
	for mesh: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if not mesh.is_visible_in_tree():
			continue
		var part: AABB = mesh.global_transform * mesh.get_aabb()
		box = part if first else box.merge(part)
		first = false
	var at := box.get_center()
	var back := maxf(box.size.x, box.size.z) * 0.95
	var forward := -node.global_basis.z
	var yaw := atan2(forward.x, forward.z) + turn
	_cam.global_position = at + Vector3(sin(yaw) * back, back * 0.35, cos(yaw) * back)
	_cam.look_at(at, Vector3.UP)
	_hold = true
	await _wait(0.4)
	await _grab(name)
	_hold = false


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	game = client.get("game")
	for i in 80:
		await _wait(0.25)
		game = client.get("game")
		if game != null and game.map != null and client.get("player") != null:
			break
	print("vehicle_play: booted at %d ms, player %s" % [Time.get_ticks_msec(), client.get("player") != null])
	var _changed = game.change_map(load("res://maps/fc_map.gd").by_id(StringName(_map)))
	await _wait(3.0)
	print("vehicle_play: map changed at %d ms" % Time.get_ticks_msec())
	var gate: Object = client.get("gate")
	for i in 240:
		if gate == null or gate.call(&"is_open"):
			break
		await _wait(0.25)
	print("vehicle_play: gate open at %d ms" % Time.get_ticks_msec())
	game.vehicles_on = true
	game.sync_vehicles()
	await _wait(1.0)
	me = client.get("player")
	veh = game.vehicles
	if not _check(veh != null and veh.spawner != null, "fc_vehicles 1 built the vehicle node on %s" % _map):
		quit(1)
		return
	me.health.invulnerable = true
	for id in game.player_ids():
		if id != me.player_id:
			game.player_for(id).set_meta(&"bot_scripted", true)
	_cam = Camera3D.new()
	_cam.fov = 60.0
	root.add_child(_cam)

	var only := OS.get_cmdline_user_args().find("--only")
	var flies_jet := only < 0 or OS.get_cmdline_user_args()[only + 1] == "jet"
	# --jet-pad <id> flies from the map's own jet pad instead of the best strip a search finds.
	var pad_at := OS.get_cmdline_user_args().find("--jet-pad")
	var pad_id := "" if pad_at < 0 else str(OS.get_cmdline_user_args()[pad_at + 1])
	var strip := {} if not flies_jet else (_runway() if pad_id.is_empty() else _pad_strip(pad_id))
	_jet.strip = strip
	var spots := _open_spots(strip)
	var water: Variant = _boat_spot()
	_check(spots.size() == 4, "open spots: %s" % [spots])
	_check(water != null, "deep water at %s of %d volumes" % [water, game.map.mechanics.water.size()])
	if flies_jet:
		_check(float(strip.get("run", 0.0)) >= 150.0, "a runway: %s" % strip)
	print("vehicle_play: spots found at %d ms" % Time.get_ticks_msec())
	var pads: Array = []
	if not strip.is_empty():
		pads.append({"id": "p_jet", "vehicle": "jet", "pos": [strip.at.x, strip.at.y + 1.2, strip.at.z], "yaw": strip.yaw, "respawn_sec": 4.0, "abandon_sec": 600.0})
	var k := 0
	# The helicopter first: its rotor needs the roomiest spot.
	for id: String in ["heli", "tank", "humvee", "motorcycle"]:
		if k >= spots.size():
			break
		var s: Dictionary = spots[k]
		pads.append({"id": "p_" + id, "vehicle": id, "pos": [s.at.x, s.at.y + 1.2, s.at.z], "yaw": s.yaw, "respawn_sec": 4.0, "abandon_sec": 600.0})
		k += 1
	if water != null:
		pads.append({"id": "p_gunboat", "vehicle": "gunboat", "pos": [water.at.x, water.at.y, water.at.z], "yaw": water.yaw, "respawn_sec": 4.0, "abandon_sec": 600.0})
	veh.pads.apply(pads)
	await _wait(5.0)
	for v: Object in veh.all_vehicles():
		print("rest %s at %s up.y %.2f speed %.1f" % [v.def.id, v.position(), v.node.global_basis.y.y, v.speed()])
		await _outside("%s_parked" % v.def.id, v.position(), 7.0, 3.0)
	await _tier_shots("" if only < 0 else OS.get_cmdline_user_args()[only + 1])
	if OS.get_cmdline_user_args().has("--textures"):
		print("vehicle_play: %d FAIL" % _fails)
		quit(1 if _fails > 0 else 0)
		return
	for id: String in IDS:
		if only >= 0 and OS.get_cmdline_user_args()[only + 1] != id:
			continue
		await _one(id)
		if veh.vehicle_of_player(me.player_id) != null:
			veh.toggle(me)

	if only < 0:
		await _bots_phase()
	print("vehicle_play: %d FAIL" % _fails)
	quit(1 if _fails > 0 else 0)

extends SceneTree

## A real match with vehicles: pads for all five kinds on a map with open ground and water, then each is boarded,
## driven or flown, its guns fired from every seat, left, destroyed and respawned, and last the bots get them.
## `gs-bootstrap/tools/gpu.sh shot . xvfb-run -a godot --path . --resolution 1280x720 --script tools/vehicle_play.gd -- --map omaha-v2 [--only tank]` writes screenshots/vehicle_play/. Every step prints a `PLAY ok|FAIL` line;
## exit 1 on any FAIL.

const FcPresentation := preload("../game/fc_presentation.gd")
const FcBindings := preload("../game/fc_bindings.gd")
const OUT_DIR := "res://screenshots/vehicle_play"
const IDS := ["tank", "humvee", "jet", "gunboat", "motorcycle"]

var client: Node = null
var game = null
var me = null
var veh = null
var _map := "omaha-v2"
var _cam: Camera3D = null
var _hold := false
var _fails := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--map")
	if at >= 0 and at + 1 < args.size():
		_map = args[at + 1]
	var _scratch := FcPresentation.use_scratch_settings("vehicle_play")
	client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	client.set("offline_bots", 3)
	root.add_child(client)
	_run.call_deferred()


func _process(_delta: float) -> bool:
	if _hold and _cam != null and not _cam.current:
		_cam.current = true
	return false


func _check(ok: bool, what: String) -> bool:
	print("PLAY %s %s" % ["ok" if ok else "FAIL", what])
	if not ok:
		_fails += 1
	return ok


func _wait(sec: float) -> void:
	await create_timer(sec, true, false, true).timeout


func _grab(name: String) -> void:
	await process_frame
	await process_frame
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


func _ground(x: float, z: float, from_y: float) -> Variant:
	var hit := _ray(Vector3(x, from_y, z), Vector3(x, from_y - 80.0, z))
	if hit.is_empty() or hit.normal.y < 0.93:
		return null
	return hit.position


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
func _open_spots() -> Array:
	var seen: Array = []
	for spawn: Transform3D in game.map.spawns:
		for ox in range(-24, 25, 12):
			for oz in range(-24, 25, 12):
				var p: Variant = _ground(spawn.origin.x + ox, spawn.origin.z + oz, spawn.origin.y + 3.0)
				# Under the map there is level ground too: keep to ground with open sky.
				if p == null or not is_nan(veh.water_surface(p.x, p.z)) or not _ray(p + Vector3.UP, p + Vector3.UP * 30.0).is_empty():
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
				if room >= 4.0:
					seen.append({"at": p, "yaw": yaw, "run": best, "room": room})
	seen.sort_custom(func(a, b) -> bool: return a.run + a.room * 4.0 > b.run + b.room * 4.0)
	var out: Array = []
	for one: Dictionary in seen:
		if out.all(func(o) -> bool: return o.at.distance_to(one.at) > 16.0):
			out.append(one)
		if out.size() == 4:
			break
	return out


## Deep water in the largest volumes, or null.
func _boat_spot() -> Variant:
	var boxes: Array = game.map.mechanics.water.duplicate() if game.map.mechanics != null else []
	boxes.sort_custom(func(a: AABB, b: AABB) -> bool: return a.size.x * a.size.z > b.size.x * b.size.z)
	for box: AABB in boxes:
		for fx: float in [0.5, 0.3, 0.7, 0.15, 0.85]:
			for fz: float in [0.5, 0.3, 0.7, 0.15, 0.85]:
				var x := box.position.x + box.size.x * fx
				var z := box.position.z + box.size.z * fz
				var top: float = box.end.y
				if _ray(Vector3(x, top + 5.0, z), Vector3(x, top - 1.0, z)).is_empty():
					return Vector3(x, top + 0.6, z)
	return null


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
	Input.action_press(&"gs_fps_forward")
	var sampler = client.get("_sampler")
	var high: float = start.y
	for i in 24:
		await _wait(0.25)
		if id == "jet" and i >= 10:
			sampler.look_at_angles(sampler.yaw, minf(sampler.pitch + 1.5, 25.0))
		high = maxf(high, v.position().y)
		if i == 8 or i == 20:
			await _grab("%s_drive_%d" % [id, i])
	Input.action_release(&"gs_fps_forward")
	var moved: float = start.distance_to(v.position())
	_check(moved > 5.0, "%s drove %.1f m in 6 s, speed %.1f, rose %.1f m, up.y %.2f" % [id, moved, v.speed(), high - start.y, v.node.global_basis.y.y])
	await _outside("%s_after_drive" % id, v.position())
	if id != "jet":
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
	await _event(FcBindings.VIEW)
	await _wait(0.6)
	await _grab("%s_first" % id)
	await _event(FcBindings.VIEW)
	await _wait(0.3)
	var total: int = v.def.seats.size()
	var held: Array = [_seat_of(v)]
	await _shoot(id, v, _seat_of(v))
	await _drive(id, v)
	for i in total - 1:
		await _event(FcBindings.VEHICLE_SEAT)
		await _wait(0.5)
		if veh.vehicle_of_player(me.player_id) != v:
			break
		var seat := _seat_of(v)
		held.append(seat)
		await _grab("%s_seat_%s" % [id, seat])
		await _shoot(id, v, seat)
	var distinct := {}
	for s in held:
		distinct[s] = true
	_check(distinct.size() == total, "%s seats switched through: %s of %d" % [id, held, total])
	if id == "jet":
		print("jet altitude at exit %.1f" % v.position().y)
	# A seat cannot be left above the hull's max_exit_speed (4 m/s): give it time to roll out.
	for i in 60:
		if v.speed() <= v.def.tuning().max_exit_speed:
			break
		await _wait(0.25)
	print("%s speed at exit %.1f m/s" % [id, v.speed()])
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


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	game = client.get("game")
	for i in 80:
		await _wait(0.25)
		game = client.get("game")
		if game != null and game.map != null and client.get("player") != null:
			break
	var _changed = game.change_map(load("res://maps/fc_map.gd").by_id(StringName(_map)))
	await _wait(3.0)
	var gate: Object = client.get("gate")
	for i in 240:
		if gate == null or gate.call(&"is_open"):
			break
		await _wait(0.25)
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

	var spots := _open_spots()
	var water: Variant = _boat_spot()
	_check(spots.size() == 4, "open spots: %s" % [spots])
	_check(water != null, "deep water at %s of %d volumes" % [water, game.map.mechanics.water.size()])
	var pads: Array = []
	var k := 0
	for id: String in ["jet", "tank", "humvee", "motorcycle"]:
		if k >= spots.size():
			break
		var s: Dictionary = spots[k]
		pads.append({"id": "p_" + id, "vehicle": id, "pos": [s.at.x, s.at.y + 1.2, s.at.z], "yaw": s.yaw, "respawn_sec": 4.0, "abandon_sec": 600.0})
		k += 1
	if water != null:
		pads.append({"id": "p_gunboat", "vehicle": "gunboat", "pos": [water.x, water.y, water.z], "yaw": 0.0, "respawn_sec": 4.0, "abandon_sec": 600.0})
	veh.pads.apply(pads)
	await _wait(5.0)
	for v: Object in veh.all_vehicles():
		print("rest %s at %s up.y %.2f speed %.1f" % [v.def.id, v.position(), v.node.global_basis.y.y, v.speed()])
		await _outside("%s_parked" % v.def.id, v.position(), 7.0, 3.0)
	var only := OS.get_cmdline_user_args().find("--only")
	for id: String in IDS:
		if only >= 0 and OS.get_cmdline_user_args()[only + 1] != id:
			continue
		await _one(id)
		if veh.vehicle_of_player(me.player_id) != null:
			veh.toggle(me)

	# The texture tiers: the same tank at the lowest and the highest setting.
	for tier: String in ["low", "ultra"]:
		client.presentation.settings.set_value(&"texture_quality", tier)
		game.vehicles.pads.set_enabled(false)
		await _wait(0.5)
		game.vehicles.pads.set_enabled(true)
		await _wait(3.0)
		var tank := _vehicle("tank")
		if tank != null:
			await _outside("quality_%s" % tier, tank.position(), 5.0, 2.0)

	if only < 0:
		await _bots_phase()
	print("vehicle_play: %d FAIL" % _fails)
	quit(1 if _fails > 0 else 0)

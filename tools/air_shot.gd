extends SceneTree

## Weather, wind, snow cover, a flying sniper bullet and a disaster in the shipped offline client: frames, plus the numbers behind them.
## `tools/air_shot.sh <map>`. Writes screenshots/air/<map>_*.png. Prints the sniper bullet's path against the straight line (drop and
## drift in metres), what the roof mask and its sky-free copy cost, and whether the rain is stopped under a roof.
## Fails (exit 1) when no bullet flies, it does not drop, the wind does not move it, no snow lies or the disaster does not start.

const FcPresentation := preload("../game/fc_presentation.gd")
const WeatherView := preload("../game/fc_weather_view.gd")
const AirSpace := preload("../game/fc_air_space.gd")
const OUT_DIR := "res://screenshots/air"

var client: Node = null
var _map := "cp-orange-x3"
var _cam: Camera3D = null
var _keeper: Keeper = null
var _failures := 0


## Runs after the client each frame, so the tool's camera stays current, and records the longest frame.
class Keeper extends Node:
	var cam: Camera3D = null
	var hold := false
	var worst_ms := 0.0
	var worst_physics_ms := 0.0
	var frames := 0

	func _ready() -> void:
		process_priority = 1 << 30

	func reset() -> void:
		worst_ms = 0.0
		worst_physics_ms = 0.0
		frames = 0

	func _process(_delta: float) -> void:
		worst_ms = maxf(worst_ms, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		worst_physics_ms = maxf(worst_physics_ms, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
		frames += 1
		if hold and not cam.current:
			cam.current = true


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--map")
	if at >= 0 and at + 1 < args.size():
		_map = args[at + 1]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var _scratch := FcPresentation.use_scratch_settings("air_shot")
	client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	client.set("offline_bots", 1)
	root.add_child(client)
	_run.call_deferred()


func _wait(sec: float) -> void:
	await create_timer(sec, true, false, true).timeout


func _check(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_failures += 1


func _grab(name: String) -> void:
	await process_frame
	await process_frame
	var path := ProjectSettings.globalize_path("%s/%s_%s.png" % [OUT_DIR, _map, name])
	var _err := root.get_texture().get_image().save_png(path)
	print("wrote %s" % path)


func _hit(from: Vector3, to: Vector3, mask: int = 1) -> Dictionary:
	return root.world_3d.direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, mask))


## The layer without the sky box where the map has one, else the world.
func _roof_mask(game) -> int:
	var box: AABB = game.map.bounds
	var top := Vector3(box.get_center().x, box.end.y + 5.0, box.get_center().z)
	return AirSpace.LAYER if not _hit(top, top + Vector3.DOWN * (box.size.y + 10.0), AirSpace.LAYER).is_empty() else 1


## The open-air ground point and level direction with the longest view: a grid over the map, one ray down a cell.
func _spot(game) -> Dictionary:
	var mask := _roof_mask(game)
	var box: AABB = game.map.bounds
	var best := {"at": game.map.spawns[0].origin, "dir": Vector3.FORWARD, "open": 0.0}
	for x in 24:
		for z in 24:
			var top := Vector3(box.position.x + box.size.x * (x + 0.5) / 24.0, box.end.y + 5.0, box.position.z + box.size.z * (z + 0.5) / 24.0)
			var ground := _hit(top, top + Vector3.DOWN * (box.size.y + 10.0), mask)
			if ground.is_empty() or ground.normal.y < 0.9:
				continue
			var eye: Vector3 = ground.position + Vector3.UP * 1.6
			var near := INF
			var far := 0.0
			var way := Vector3.FORWARD
			for n in 32:
				var dir := Vector3(sin(n * TAU / 32.0), 0.0, cos(n * TAU / 32.0))
				var hit := _hit(eye, eye + dir * 400.0)
				var open: float = 400.0 if hit.is_empty() else eye.distance_to(hit.position)
				near = minf(near, open)
				if open > far:
					far = open
					way = dir
			# A point outside the shell sees 400 m of nothing; one against a wall has no room for the player.
			if near > 1.5 and far < 399.0 and far > float(best["open"]):
				best = {"at": ground.position + Vector3.UP * 0.05, "dir": way, "open": far}
	return best


## A spawn with a roof over it, or an empty dictionary.
func _indoors(game) -> Dictionary:
	var mask := _roof_mask(game)
	for spawn: Transform3D in game.map.spawns:
		if not _hit(spawn.origin + Vector3.UP * 1.6, spawn.origin + Vector3.UP * 12.0, mask).is_empty():
			return {"at": spawn.origin, "dir": -spawn.basis.z}
	return {}


func _weather(game, kind: StringName, speed: float, dir: float) -> void:
	game.air.weather = kind
	game.air.wind_speed = speed
	game.air.wind_dir = dir
	game.air.intensity = 1.0
	_keeper.reset()
	var t := Time.get_ticks_usec()
	game.air.reroll()
	print("%s: roll and draw %.2f ms" % [kind, (Time.get_ticks_usec() - t) / 1000.0])
	var view := _view()
	if view == null or game.air.doc.is_empty():
		return
	t = Time.get_ticks_usec()
	view._weather.clear()
	var cleared := Time.get_ticks_usec()
	var _applied = view._weather.apply(game.air.doc)
	var applied := Time.get_ticks_usec()
	view.rebake_roofs()
	print("  again, warm: clear %.2f ms, apply %.2f ms, roofs %.2f ms" % [(cleared - t) / 1000.0, (applied - cleared) / 1000.0,
		(Time.get_ticks_usec() - applied) / 1000.0])


## The client's weather view.
func _view() -> Node:
	for node in root.find_children("*", "Node3D", true, false):
		if node.get_script() == WeatherView:
			return node
	return null


## Waits until the snow is read off the map and drawn, 60 s at most, and says what that took.
func _snow_drawn() -> void:
	var cover = _view()._snow
	var t := Time.get_ticks_msec()
	var longest := {}
	var last := Time.get_ticks_usec()
	while not cover.is_ready_to_draw() and Time.get_ticks_msec() - t < 60000:
		var phase: int = cover._phase
		await process_frame
		var now := Time.get_ticks_usec()
		longest[phase] = maxf(float(longest.get(phase, 0.0)), snappedf((now - last) / 1000.0, 0.1))
		last = now
	print("  snow bake, longest frame by phase, ms: %s" % longest)
	_check(cover.is_ready_to_draw() and cover.piece_count() > 0, "snow is drawn: %d pieces after %d ms" % [cover.piece_count(), Time.get_ticks_msec() - t])


func _run() -> void:
	var game = null
	for i in range(240):
		await _wait(0.25)
		game = client.get("game")
		if game != null and game.map != null and client.get("player") != null:
			break
	var def = load("res://maps/fc_map.gd").by_id(StringName(_map))
	if def == null or game == null:
		print("FAIL no map %s or no game" % _map)
		quit(1)
		return
	var _changed = game.change_map(def)
	await _wait(3.0)
	var gate: Object = client.get("gate")
	for i in range(480):
		if gate == null or gate.call(&"is_open"):
			break
		await _wait(0.25)
	if game.air == null or game.bullet_bridge == null:
		print("FAIL no air or no bullets in this build")
		quit(1)
		return
	var me = client.get("player")
	_cam = Camera3D.new()
	_cam.fov = 70.0
	_cam.far = 2000.0
	root.add_child(_cam)
	_keeper = Keeper.new()
	_keeper.cam = _cam
	root.add_child(_keeper)
	me.health.invulnerable = true
	for id in game.player_ids():
		if id != me.player_id:
			game.player_for(id).set_meta(&"bot_scripted", true)
	var spot := _spot(game)
	var dir: Vector3 = spot["dir"]
	print("spot %s open %.0f m" % [spot["at"], spot["open"]])
	_place(me, spot["at"], dir)
	await _wait(1.0)
	var given = me.arsenal.give(&"sniper")
	var _drawn = me.arsenal.equip(int(given.value.def.slot)) if given.ok else false
	_check(given.ok, "the sniper rifle is in hand")

	_weather(game, &"clear", 0.0, 0.0)
	await _wait(2.0)
	await _grab("0_clear")
	var still := await _shot(game, me, dir, "")
	var across := rad_to_deg(atan2(dir.x, -dir.z)) + 90.0
	_weather(game, &"rain", 15.0, fposmod(across, 360.0))
	await _wait(6.0)
	print("rain: worst frame %.2f ms, worst physics %.2f ms over %d frames" % [_keeper.worst_ms, _keeper.worst_physics_ms, _keeper.frames])
	await _grab("1_rain")
	var inside := _indoors(game)
	if not inside.is_empty():
		_place(me, inside["at"], inside["dir"])
		await _wait(6.0)
		await _grab("1_rain_indoors")
		_place(me, spot["at"], dir)
		await _wait(3.0)
	var blown := await _shot(game, me, dir, "2_bullet")
	_check(still.x > 0.0, "the bullet drops: %.3f m" % still.x)
	_check(absf(blown.y - still.y) > 0.004, "a 15 m/s crosswind moves it: %.3f m, still air %.3f m" % [blown.y, still.y])

	_weather(game, &"snow", 4.0, 0.0)
	game.air.depth_at_start = 1.0
	game.air.changed.emit()
	_place(me, spot["at"], dir, -12.0)
	await _snow_drawn()
	await _wait(6.0)
	print("snow: worst frame %.2f ms, worst physics %.2f ms over %d frames" % [_keeper.worst_ms, _keeper.worst_physics_ms, _keeper.frames])
	_check(game.air.snow_depth() > 0.9, "snow lies %.2f deep" % game.air.snow_depth())
	await _grab("3_snow")
	_roofs(game)
	_place(me, spot["at"], dir, 5.0)

	await _tornado(game, spot, dir)
	print("air_shot: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


## A tornado crossing the spot's open side, three frames of it.
func _tornado(game, spot: Dictionary, dir: Vector3) -> void:
	_weather(game, &"rain", 8.0, 0.0)
	game.air.disasters_on = true
	game.air.sync_disasters()
	await _wait(0.5)
	var at: Vector3 = spot["at"] + dir * minf(float(spot["open"]) * 0.6, 60.0)
	var began = game.air.disasters.manager.start(&"tornado", {"origin": at, "duration": 24.0, "heading": atan2(dir.z, -dir.x)}) if game.air.disasters != null else null
	_check(began != null and began.ok, "a tornado starts%s" % ("" if began == null or began.ok else ": " + str(began)))
	await _wait(6.0)
	for n in 3:
		await _wait(3.0)
		if began != null and began.ok:
			_watch(spot["at"], began.value)
		await _grab("4_tornado_%d" % n)


## Looks at the funnel of [param event] where it is now (it crosses its origin halfway through), from above head height.
func _watch(from: Vector3, event) -> void:
	var at := GSDisasterTornado.centre(event, event.elapsed)
	_cam.global_position = from + Vector3.UP * 6.0
	_cam.look_at(at + Vector3.UP * 20.0, Vector3.UP)
	_keeper.hold = true
	_cam.current = true
	print("  the funnel is at %s, %.0f m away, strength %.2f" % [at, from.distance_to(at), event.envelope()])


## Teleports [param me] and turns the client's own look sampler too, or the next tick swings the view back.
func _place(me, at: Vector3, dir: Vector3, pitch: float = 0.0) -> void:
	var yaw := rad_to_deg(atan2(-dir.x, -dir.z))
	me.controller.teleport(at, yaw, pitch)
	var sampler = client.get("_sampler")
	if sampler != null:
		sampler.look_at_angles(yaw, pitch)


## Fires the rifle through the bullets layer the match uses, one tick at a time, and returns how far the bullet fell below and drifted off
## the straight line by its last tick. Named shots are filmed from beside the bullet.
func _shot(game, me, dir: Vector3, name: String) -> Vector2:
	var bullets = game.bullet_bridge.bullets
	for i in 200:
		if bullets.count() == 0 and me.arsenal.current() != null:
			break
		await physics_frame
	var held = me.arsenal.current()
	held.magazine = held.def.magazine
	var hz := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = 4
	Engine.time_scale = 4.0 / hz
	var from := Vector3.INF
	var line := Vector3.ZERO
	var last := Vector2.ZERO
	var frame := 0
	for i in 240:
		# A press can fall on a weapon still coming up, so the trigger is pulled again until a bullet is out.
		if frame == 0 and i % 8 == 0:
			Input.action_press(&"arena_fire")
		elif frame == 0 and i % 8 == 4:
			Input.action_release(&"arena_fire")
		await physics_frame
		await process_frame
		if bullets.count() == 0:
			if frame > 0:
				break
			continue
		Input.action_release(&"arena_fire")
		var at: Vector3 = bullets._pos[0]
		if from == Vector3.INF:
			from = at
			line = (bullets._vel[0] as Vector3).normalized()
		var off := (at - from) - line * (at - from).dot(line)
		last = Vector2(-off.y, off.dot(line.cross(Vector3.UP).normalized()))
		print("  bullet %d: %.1f m out, %.0f m/s, drop %.3f m, drift %.3f m" % [frame, from.distance_to(at), bullets._vel[0].length(), last.x, last.y])
		if name != "" and frame < 5:
			if frame % 2 == 1:
				_cam.global_position = at + dir.cross(Vector3.UP).normalized() * 6.0 + Vector3.UP * 0.8 - dir * 4.0
				_cam.look_at(at - dir * 3.0, Vector3.UP)
				_keeper.hold = true
				_cam.current = true
			await _grab("%s_%d%s" % [name, frame, "_side" if _keeper.hold else ""])
			if _keeper.hold:
				_keeper.hold = false
				_cam.current = false
				me.camera.current = true
		frame += 1
	Input.action_release(&"arena_fire")
	Engine.physics_ticks_per_second = hz
	Engine.time_scale = 1.0
	_check(frame > 0, "a bullet flew %d ticks" % frame)
	await _wait(1.0)
	return last


## What a roof is on here, and what making the sky-free copy costs on this map.
func _roofs(game) -> void:
	var sky := 0
	for child in game.map.collision_root.get_children():
		if child.get_meta(&"hull_kind", "") == "sky":
			sky += 1
	var space := (load("res://game/fc_air_space.gd") as GDScript).new() as Node
	root.add_child(space)
	var t := Time.get_ticks_usec()
	var copied: bool = space.prepare(game.map.collision_root)
	print("roofs: %d sky hulls, copy %s in %.2f ms" % [sky, copied, (Time.get_ticks_usec() - t) / 1000.0])
	space.queue_free()
	for fx in root.find_children("*", "", true, false):
		if &"roof_layers" in fx:
			print("roof mask on %s: layers %d" % [fx.get_path(), int(fx.roof_layers)])
			if fx.has_method(&"rebake_roofs"):
				t = Time.get_ticks_usec()
				fx.rebake_roofs()
				print("rebake call %.2f ms" % ((Time.get_ticks_usec() - t) / 1000.0))

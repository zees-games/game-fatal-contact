extends SceneTree

## The sky under weather and time of day in the shipped offline client: clear, rain, storm, snow, night, dusk, then clear again.
## `tools/weather_sky_shot.gd -- --map <id>` writes screenshots/sky/<map>_*.png. Fails (exit 1) when the last clear frame's brightness
## does not come back to the first one's.
## `--from 3` goes from the first clear frame straight to frame 3, to finish a run the GPU box cut short.

const FcPresentation := preload("../game/fc_presentation.gd")
const WeatherView := preload("../game/fc_weather_view.gd")
const AirSpace := preload("../game/fc_air_space.gd")
const OUT_DIR := "res://screenshots/sky"

var client: Node = null
var _map := "cp-orange-x3"
var _from := 1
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
	var game_sec := 0.0

	func _ready() -> void:
		process_priority = 1 << 30

	func reset() -> void:
		worst_ms = 0.0
		worst_physics_ms = 0.0
		frames = 0

	func _process(delta: float) -> void:
		game_sec += delta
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
	var from_at := args.find("--from")
	if from_at >= 0 and from_at + 1 < args.size():
		_from = int(args[from_at + 1])
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var _scratch := FcPresentation.use_scratch_settings("weather_sky_shot")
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


## The spawn point under open sky, and the level direction, with the longest view.
func _spot(game) -> Dictionary:
	var mask := _roof_mask(game)
	var best := {"at": game.map.spawns[0].origin, "dir": Vector3.FORWARD, "open": 0.0}
	for spawn: Transform3D in game.map.spawns:
		var eye: Vector3 = spawn.origin + Vector3.UP * 1.6
		if mask == AirSpace.LAYER and not _hit(eye, eye + Vector3.UP * 200.0, mask).is_empty():
			continue
		for n in 32:
			var dir := Vector3(sin(n * TAU / 32.0), 0.0, cos(n * TAU / 32.0))
			var hit := _hit(eye, eye + dir * 400.0)
			var open: float = 400.0 if hit.is_empty() else eye.distance_to(hit.position)
			if open < 399.0 and open > float(best["open"]):
				best = {"at": spawn.origin, "dir": dir, "open": open}
	return best


## The client's weather view.
func _view() -> Node:
	for node in root.find_children("*", "Node3D", true, false):
		if node.get_script() == WeatherView:
			return node
	return null


## Whether the kill view covers the frame.
func _kill_view_on() -> bool:
	var view: Object = client.get("killview")
	return view != null and view.call(&"is_active")


## Nobody shoots the player while the frames are taken. Again after each wait, as a new life brings a new body.
func _quiet(game) -> void:
	client.get("player").health.invulnerable = true
	for id in game.player_ids():
		if id != client.get("player").player_id:
			game.player_for(id).set_meta(&"bot_scripted", true)


## Mean brightness of the frame, after saving it.
func _shot(game, name: String, kind: StringName, hour: String = "map", level: float = 1.0, fade: bool = false) -> float:
	game.air.weather = kind
	game.air.wind_speed = 2.0
	game.air.intensity = 1.0
	game.air.reroll()
	game.air.time_of_day = hour
	game.air.light_level = level
	game.air._set_sky()
	if fade:
		await _wait(1.0)
		await _grab(name + "_after_1s")
		await _wait(1.0)
		await _grab(name + "_after_2s")
	# The sky fades in game time, which runs slower than the clock where frames are long (software rendering).
	var settled := _keeper.game_sec + 4.0
	await _wait(8.0)
	while _keeper.game_sec < settled or _kill_view_on():
		await process_frame
	await _grab(name)
	var image := root.get_texture().get_image()
	image.resize(64, 36, Image.INTERPOLATE_BILINEAR)
	var sum := 0.0
	for y in 36:
		for x in 64:
			sum += image.get_pixel(x, y).get_luminance()
	var mean := sum / (64.0 * 36.0)
	print("%s: mean brightness %.3f, hud gate %s" % [name, mean, client.get("gate") == null or client.get("gate").call(&"is_open")])
	return mean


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
	_quiet(game)
	await _wait(3.0)
	_quiet(game)
	var gate: Object = client.get("gate")
	for i in range(480):
		if gate == null or gate.call(&"is_open"):
			break
		await _wait(0.25)
	_quiet(game)
	_cam = Camera3D.new()
	_cam.fov = 80.0
	_cam.far = 4000.0
	root.add_child(_cam)
	_keeper = Keeper.new()
	_keeper.cam = _cam
	root.add_child(_keeper)
	var spot := _spot(game)
	var dir: Vector3 = spot["dir"]
	print("spot %s open %.0f m" % [spot["at"], spot["open"]])
	_cam.global_position = (spot["at"] as Vector3) + Vector3.UP * 2.6
	_cam.look_at(_cam.global_position + dir * 10.0, Vector3.UP)
	_keeper.hold = true
	_cam.current = true
	_check(ClassDB.class_exists(&"GSSimSkyLight"), "the native sky is in this build")
	# After the keeper: the rain falls around the current camera, which the client sets to its own first.
	for node in root.find_children("*", "GSSimMatchAirView", true, false):
		node.process_priority = _keeper.process_priority + 1
	var first := await _shot(game, "0_clear", &"clear")
	for step: Array in [
		["1_rain", &"rain", "map", 1.0, true],
		["2_storm", &"storm", "map", 1.0, false],
		["3_snow", &"snow", "map", 1.0, false],
		["4_night", &"clear", "night", 1.0, false],
		["5_dusk", &"clear", "dusk", 1.0, false],
		["6_dark", &"clear", "map", 0.3, false],
	]:
		if int((step[0] as String).left(1)) >= _from:
			await _shot(game, step[0], step[1], step[2], step[3], step[4])
	var last := await _shot(game, "7_clear_again", &"clear")
	_check(absf(first - last) < 0.02, "clear comes back: %.3f then %.3f" % [first, last])
	print("weather_sky_shot: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)

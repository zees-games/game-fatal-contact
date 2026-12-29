extends Node
## The lab half of the motion course: one avatar (or two) on no map, no server, driven the way fc_player_figure.gd
## drives a watched body, recorded by recorder.gd. Prints the recording as gzip + base64 lines ("MREC ..."), since the
## run may be on another box; report.py and compare.py read the log.
## Run: hv <worktree> scene res://tools/motion_course/lab.tscn > lab.log
##      python3 -I tools/motion_course/report.py lab.log --save screenshots/motion_course/<run>

## Bump on any change to what a scenario does. Written as a negative course_version, so a lab run never compares with a course run.
const VERSION := 3
const DT := 1.0 / 60.0

var _t: Object
var _figure_script: GDScript
var _team_bodies: GDScript
var _fingers: GDScript
## fc_player_tunables.gd's GAIT; `-- --gait 0,0,0` (start, brake, sprint floor) records other values.
var _gait: Dictionary = {}
## `-- --only run,sprint` records just those scenarios.
var _only: PackedStringArray = PackedStringArray()
## The body drawn: one of the pack's, or "kit" for the stock people.
var _body := "fc_swat"
## The figure's own settings for this pass, "key=value,key=value"; "-" leaves them.
var _tune := "-"
var _recorder: RefCounted = (load("res://tools/motion_course/recorder.gd") as GDScript).new()


func _ready() -> void:
	get_tree().create_timer(1500.0).timeout.connect(func() -> void: get_tree().quit(2))
	var args := OS.get_cmdline_user_args()
	var at := args.find("--only")
	if at >= 0 and at + 1 < args.size():
		_only = args[at + 1].split(",", false)
	_t = (load("res://game/fc_player_tunables.gd") as GDScript).call(&"make")
	_read_gait(args)
	# `-- --tune floor_turn_accel=0/-` records everything once per setting, each recording after a "VARIANT" line.
	at = args.find("--tune")
	var tunes := args[at + 1].split("/", false) if at >= 0 and at + 1 < args.size() else PackedStringArray(["-"])
	_figure_script = load("res://game/fc_player_figure.gd")
	_team_bodies = load("res://game/fc_team_bodies.gd")
	_fingers = load("res://game/fc_body_fingers.gd")
	if _figure_script == null or _team_bodies == null or _fingers == null:
		print("MREC_FAIL scripts did not load")
		get_tree().quit(1)
		return
	# The match's own body (`--body kit`, or `body=kit` in a tune, for the stock people, whose runs keep the kit's stride). Never fall back to them in
	# silence: their legs are other legs.
	at = args.find("--body")
	var body := args[at + 1] if at >= 0 and at + 1 < args.size() else "fc_swat"
	var variants := args.has("--tune")
	for tune: String in tunes:
		_tune = tune
		_body = body
		for pair: String in tune.split(","):
			if pair.begins_with("body="):
				_body = pair.get_slice("=", 1)
		if _body != "kit" and not (_team_bodies.call(&"register", _body, "res://assets/team_bodies,user://team_bodies") as Array).has(StringName(_body)):
			print("MREC_FAIL no body %s in res://assets/team_bodies (fetch the pack in content.lock.json, or ask for --body kit)" % _body)
			get_tree().quit(1)
			return
		if variants:
			print("VARIANT ", tune)
		_recorder = (load("res://tools/motion_course/recorder.gd") as GDScript).new()
		await _run_all()
		_print_recording()
	get_tree().quit(0)


func _print_recording() -> void:
	var bytes: PackedByteArray = JSON.stringify(_recorder.call(&"data", -VERSION)).to_utf8_buffer()
	var packed := Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_GZIP))
	for i in range(0, packed.length(), 4000):
		print("MREC " + packed.substr(i, 4000))
	print("MREC_END %d" % packed.length())


func _read_gait(args: PackedStringArray) -> void:
	_gait = (load("res://game/fc_player_tunables.gd") as GDScript).get_script_constant_map()["GAIT"].duplicate()
	var at := args.find("--gait")
	if at < 0 or at + 1 >= args.size():
		return
	var given := args[at + 1].split_floats(",")
	var keys: Array = _gait.keys()
	for i: int in mini(given.size(), keys.size()):
		_gait[keys[i]] = given[i]


func _figure(id: int) -> Node3D:
	var figure: Node3D = (load("res://addons/gs_player_char/nodes/gs_humanoid_figure.gd") as GDScript).new()
	add_child(figure)
	var height: float = _t.get(&"stand_height")
	figure.set(&"own_look_down_back", 0.0)
	figure.set(&"floor_reach", 0.6)
	var max_speed: float = _t.get(&"max_speed")
	var mid: float = max_speed * (1.0 + float(_t.get(&"walk_speed_scale"))) * 0.5
	figure.call(&"set_run_speeds", mid, mid - 0.3)
	figure.set(&"sprint_speed", 4.8)
	figure.set(&"run_clip_max_speed", 8.0)
	for key: StringName in _gait:
		figure.set(key, _gait[key])
	if _tune != "-":
		for pair: String in _tune.split(","):
			var key := StringName(pair.get_slice("=", 0))
			if key == &"body":
				continue
			figure.set(key, str_to_var(pair.get_slice("=", 1)))
			if id == 1 and _recorder.call(&"data", 0).get("clips", {}).is_empty():
				print("TUNED ", key, " ", figure.get(key))
	var look: Object = _team_bodies.call(&"look_of", null, StringName("arena-player-%08d" % id), 1, id)
	if _body != "kit":
		look.set(&"body", StringName(_body))
		look.set(&"top", Color.WHITE)
	_fingers.call(&"mend", look.get(&"body"))
	figure.call(&"build", look, height)
	var carry: Object = figure.get(&"carry")
	var high: bool = _figure_script.call(&"_head_high", figure, height)
	carry.set(&"class_styles", _figure_script.call(&"_carry_styles_high" if high else &"_carry_styles"))
	carry.call(&"set_class", &"rifle")
	carry.set(&"weight", 1.0)
	figure.set(&"at_eye", true)
	return figure


## One body's input state.
func _state(id: int, at: Vector3) -> Dictionary:
	return {"figure": _figure(id), "pos": at, "vel": Vector3.ZERO, "yaw": 0.0, "crouch": 0.0, "air": false, "vy": 0.0, "motion": {}}


## Source-style ground movement toward [param wish] metres a second (what the game's motor does).
func _move(s: Dictionary, wish: Vector3) -> void:
	var v: Vector3 = s.vel
	if not s.air:
		var speed := v.length()
		if speed > 0.0:
			var drop := maxf(speed, float(_t.get(&"stop_speed"))) * float(_t.get(&"friction")) * DT
			v *= maxf(speed - drop, 0.0) / speed
		var want := wish.length()
		if want > 0.0:
			var dir := wish / want
			var add := want - v.dot(dir)
			if add > 0.0:
				v += dir * minf(add, float(_t.get(&"accelerate")) * want * DT)
	s.vel = v
	if s.air:
		s.vy -= float(_t.get(&"gravity")) * DT
		s.pos.y += s.vy * DT
		if s.pos.y <= 0.0:
			s.pos.y = 0.0
			s.vy = 0.0
			s.air = false
	s.pos += v * DT


func _step(s: Dictionary, c: Dictionary) -> void:
	var figure: Node3D = s.figure
	var carry: Object = figure.get(&"carry")
	s.yaw = c.get("yaw", s.yaw)
	if c.get("jump", false) and not s.air:
		s.air = true
		s.vy = sqrt(2.0 * float(_t.get(&"gravity")) * float(_t.get(&"jump_height")))
	var basis := Basis(Vector3.UP, s.yaw)
	var local: Vector2 = c.get("move", Vector2.ZERO)  # x right, y forward
	var speed: float = c.get("speed", float(_t.get(&"max_speed")))
	var wish := basis * Vector3(local.x, 0.0, -local.y)
	_move(s, wish.normalized() * speed if local != Vector2.ZERO else Vector3.ZERO)
	s.crouch = move_toward(s.crouch, 1.0 if c.get("crouch", false) else 0.0, DT / 0.15)
	figure.position = s.pos
	figure.rotation = Vector3(0.0, s.yaw, 0.0)
	var motion: Dictionary = s.motion
	var v: Vector3 = s.vel + Vector3(0.0, s.vy, 0.0)
	motion["on_floor"] = not s.air
	motion["vertical"] = v.y
	motion["crouched"] = s.crouch > 0.5
	motion["crouch"] = s.crouch
	motion["sliding"] = false
	motion["swimming"] = false
	motion["climbing"] = false
	motion["alive"] = true
	motion["wall_running"] = false
	motion["velocity"] = v
	motion["wall"] = Plane()
	motion["aim"] = c.get("aim", 0.0)
	motion["sprinting"] = c.get("sprint", false)
	figure.call(&"set_motion", motion)
	figure.call(&"set_hold", 1)
	carry.set(&"reloading", c.get("reload", false))
	if c.get("fire", false):
		carry.call(&"fired")
	if c.get("flinch", false):
		figure.call(&"flinch")
	figure.call(&"animate", Vector2(v.x, v.z).length(), DT)


## Marks on the recording each control that has just been pressed, and the movement being let go.
func _mark(now: Dictionary, last: Dictionary) -> void:
	for key: String in ["move", "jump", "crouch", "aim", "fire", "reload", "flinch"]:
		var held: bool = _held(now, key)
		if held and not _held(last, key):
			_recorder.call(&"event", "hit" if key == "flinch" else key)
		elif key == "move" and not held and _held(last, key):
			_recorder.call(&"event", "release")


func _held(c: Dictionary, key: String) -> bool:
	match key:
		"move":
			return c.get("move", Vector2.ZERO) != Vector2.ZERO
		"aim":
			return absf(c.get("aim", 0.0)) > 0.001
	return c.get(key, false)


## [param script] returns the controls at a time in seconds. One second of standing is run first and not kept.
func _scenario(name: String, seconds: float, script: Callable, ids: Array = [1]) -> void:
	if not _only.is_empty() and name not in _only:
		return
	var bodies: Array = []
	var last: Array = []
	for i: int in ids.size():
		bodies.append(_state(ids[i], Vector3(i * 2.0, 0.0, 0.0)))
		last.append({})
	for i: int in 60:
		for s: Dictionary in bodies:
			_step(s, {})
		await get_tree().process_frame
	for i: int in int(seconds / DT):
		var t: float = i * DT
		for n: int in bodies.size():
			var s: Dictionary = bodies[n]
			var controls: Dictionary = script.call(t)
			_step(s, controls)
			var figure: Node3D = s.figure
			_recorder.call(&"begin", name if n == 0 else "%s@%d" % [name, n + 1], figure.call(&"skeleton"))
			_mark(controls, last[n])
			last[n] = controls
			_recorder.call(&"sample", t, figure.transform, Vector2(s.vel.x, s.vel.z).length(), s.air, String(figure.get(&"clip")), float(figure.get(&"sprint_raw")))
		await get_tree().process_frame
	print("recorded ", name)
	for s: Dictionary in bodies:
		s.figure.queue_free()


func _run_all() -> void:
	var fwd := Vector2(0, 1)
	var walk: float = float(_t.get(&"max_speed")) * float(_t.get(&"walk_speed_scale"))
	var sprint: float = float(_t.get(&"max_speed")) * float(_t.get(&"sprint_speed_scale"))
	await _scenario("idle", 6.0, func(_x: float) -> Dictionary: return {})
	await _scenario("run", 4.5, func(t: float) -> Dictionary: return {"move": fwd} if t >= 0.5 and t < 3.0 else {})
	await _scenario("walk", 4.5, func(t: float) -> Dictionary: return {"move": fwd, "speed": walk} if t >= 0.5 and t < 3.0 else {})
	await _scenario("backpedal", 4.5, func(t: float) -> Dictionary: return {"move": -fwd} if t >= 0.5 and t < 3.0 else {})
	await _scenario("sprint", 4.5, func(t: float) -> Dictionary: return {"move": fwd, "speed": sprint, "sprint": true} if t >= 0.5 and t < 3.0 else {})
	# The key still held as the body stops (into a wall, or between two inputs), then eased to a walk, then a run let down to a walk.
	await _scenario("sprint_held", 4.5, func(t: float) -> Dictionary: return {"move": fwd, "speed": sprint, "sprint": true} if t >= 0.5 and t < 3.0 else {"sprint": t >= 0.5})
	await _scenario("sprint_walk", 5.0, func(t: float) -> Dictionary: return {"move": fwd, "speed": sprint if t < 2.5 else walk, "sprint": t < 2.5} if t >= 0.5 else {})
	await _scenario("sprint_slowed", 5.0, func(t: float) -> Dictionary: return {"move": fwd, "speed": sprint if t < 2.5 else walk, "sprint": true} if t >= 0.5 else {})
	await _scenario("run_walk", 5.0, func(t: float) -> Dictionary: return {"move": fwd, "speed": float(_t.get(&"max_speed")) if t < 2.5 else walk} if t >= 0.5 else {})
	await _scenario("tap", 3.0, func(t: float) -> Dictionary: return {"move": fwd} if t >= 0.5 and t < 0.7 else {})
	await _scenario("strafe", 4.8, func(t: float) -> Dictionary: return {"move": Vector2(1 if int(t / 0.8) % 2 == 0 else -1, 0)} if t < 4.0 else {})
	await _scenario("turn_fast", 3.0, func(t: float) -> Dictionary: return {"yaw": clampf((t - 0.5) / 0.1, 0.0, 1.0) * PI * 0.5})
	await _scenario("turn_slow", 4.0, func(t: float) -> Dictionary: return {"yaw": clampf((t - 0.5) / 2.0, 0.0, 1.0) * PI})
	await _scenario("run_turn", 3.5, func(t: float) -> Dictionary: return {"move": fwd, "yaw": clampf((t - 1.5) / 0.25, 0.0, 1.0) * PI * 0.5})
	await _scenario("crouch", 5.0, func(t: float) -> Dictionary: return {"crouch": t >= 0.5 and t < 4.0, "move": fwd if t >= 1.5 and t < 3.0 else Vector2.ZERO, "speed": walk})
	await _scenario("jump", 3.0, func(t: float) -> Dictionary: return {"jump": absf(t - 0.5) < DT * 0.5})
	await _scenario("run_jump", 3.5, func(t: float) -> Dictionary: return {"move": fwd, "jump": absf(t - 1.5) < DT * 0.5})
	await _scenario("aim", 5.0, func(t: float) -> Dictionary: return {"aim": sin(clampf((t - 0.5) / 4.0, 0.0, 1.0) * TAU) * 0.8})
	await _scenario("fire", 3.0, func(t: float) -> Dictionary: return {"fire": t >= 0.5 and t < 2.0 and int(t / DT) % 6 == 0})
	await _scenario("reload", 4.0, func(t: float) -> Dictionary: return {"reload": t >= 0.5 and t < 3.0})
	await _scenario("hit", 2.5, func(t: float) -> Dictionary: return {"flinch": absf(t - 0.5) < DT * 0.5})
	await _scenario("pair_idle", 6.0, func(_x: float) -> Dictionary: return {}, [1, 2])
	await _scenario("pair_run", 4.0, func(_x: float) -> Dictionary: return {"move": fwd}, [1, 2])

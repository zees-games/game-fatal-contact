extends GSGameCheckSuite

## Shift sprints: a player holding sprint runs faster than one running, on the GDScript motor, the native motor tick
## and with the speed rewritten between ticks (the effects and the carrier slowdown do that and drop the native tunables cache).

const FcPlayer := preload("../game/fc_player.gd")
const FcBindings := preload("../game/fc_bindings.gd")
const STEP := 1.0 / 33.0


var _world: Node3D


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_world = Node3D.new()
	add_child(_world)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 2.0, 400.0)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position = Vector3(0.0, -1.0, 0.0)
	_world.add_child(floor_body)
	_run.call_deferred()


func _speed(native: bool, buttons: int, rewrite_speed: bool, release_at: int = -1) -> float:
	GSFpsMotor.native_tick = native
	GSFpsMotor.native_full = native
	GSFpsPhysicsBody.native_enabled = native
	var t := FcPlayer.fc_tunables()
	var body: GSFpsBody = GSFpsPhysicsBody.for_node(_world) if native else GSFpsFlatBody.with_floor(0.0)
	var motor := GSFpsMotor.new(t, body)
	var s := GSFpsState.new()
	s.mode = GSFpsState.Mode.GROUND
	var c := GSFpsCommand.new()
	c.move = Vector2(0.0, 1.0)
	c.buttons = buttons
	for i in 120:
		if i == release_at:
			c.buttons = 0
		if rewrite_speed:
			t.max_speed = 5.74 + (0.5 if i % 2 == 0 else 0.0)
		motor.simulate(s, c, STEP)
	return Vector2(s.velocity.x, s.velocity.z).length()


## The server's loop: the motor ticked through [GSFpsMotorBatch] with a hull world, as FcServer runs its players.
func _batched(buttons: int, release_at: int = -1) -> float:
	GSFpsMotor.native_tick = true
	GSFpsMotor.native_full = true
	GSFpsPhysicsBody.native_enabled = true
	var t := FcPlayer.fc_tunables()
	var physics := GSFpsPhysicsBody.for_node(_world)
	var body: GSFpsBody = GSFpsHullBody.new().wrap(physics, func() -> Array: return [])
	var world: Object = ClassDB.instantiate(&"GSSimHullWorld")
	body.set_hull_world(world, 0)
	var motor := GSFpsMotor.new(t, body)
	var s := GSFpsState.new()
	s.mode = GSFpsState.Mode.GROUND
	var c := GSFpsCommand.new()
	c.move = Vector2(0.0, 1.0)
	c.buttons = buttons
	var batch := GSFpsMotorBatch.new()
	for i in 120:
		if i == release_at:
			c.buttons = 0
		var p := s.position
		world.begin(PackedInt64Array([100]), PackedFloat64Array([p.x, p.y, p.z, t.radius, t.stand_height, 7]), Callable(), 1.0e9)
		batch.start(STEP)
		var row := batch.add(motor, s, c)
		var told := batch.finish(row)
		if not told:
			world.moved(0, s.position.x, s.position.y, s.position.z)
		world.end()
	return Vector2(s.velocity.x, s.velocity.z).length()


## The key path: the game's own binding table on its defaults, Shift held, through the sampler the client uses.
func _shift_sprints() -> void:
	var keys := FcBindings.make()
	for row in keys.rows:
		keys.apply_row(row, str(row["default"]))
	var t := FcPlayer.fc_tunables()
	var sampler := GSFpsSampler.new(t)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_SHIFT
	key.keycode = KEY_SHIFT
	key.pressed = true
	_check(InputMap.event_is_action(key, FcBindings.DASH), "Shift is the Dash row's key on the defaults")
	Input.action_press(FcBindings.DASH)
	Input.action_press(&"gs_fps_forward")
	var command := sampler.sample(STEP)
	Input.action_release(FcBindings.DASH)
	Input.action_release(&"gs_fps_forward")
	_check(command.is_pressed(GSFpsCommand.BUTTON_SPRINT) and command.move != Vector2.ZERO,
		"holding the Dash action while moving puts the sprint bit on the command", "buttons %d move %s" % [command.buttons, command.move])


## Press, hold, release: the sprint bit drops with the key, and the speed falls back to a run (no stuck sprint).
func _release_stops_sprint() -> void:
	var keys := FcBindings.make()
	for row in keys.rows:
		keys.apply_row(row, str(row["default"]))
	var sampler := GSFpsSampler.new(FcPlayer.fc_tunables())
	Input.action_press(FcBindings.DASH)
	Input.action_press(&"gs_fps_forward")
	var held := sampler.sample(STEP)
	var held2 := sampler.sample(STEP)
	Input.action_release(FcBindings.DASH)
	var released := sampler.sample(STEP)
	var released2 := sampler.sample(STEP)
	Input.action_release(&"gs_fps_forward")
	_check(held.is_pressed(GSFpsCommand.BUTTON_SPRINT) and held2.is_pressed(GSFpsCommand.BUTTON_SPRINT), "sprint stays on while Dash is held")
	_check(not released.is_pressed(GSFpsCommand.BUTTON_SPRINT) and not released2.is_pressed(GSFpsCommand.BUTTON_SPRINT),
		"releasing Dash while still moving drops the sprint bit on the next command", "buttons %d / %d" % [released.buttons, released2.buttons])
	for native: bool in [false, true]:
		for rewrite: bool in [false, true]:
			var run := _speed(native, 0, rewrite)
			var after := _speed(native, GSFpsCommand.BUTTON_SPRINT, rewrite, 60)
			_check(absf(after - run) < run * 0.03, "speed falls back to a run after release (native %s, rewrites %s)" % [native, rewrite], "%.2f vs run %.2f" % [after, run])


## Every held role (sprint, crouch, walk, jump) drops with its key, also when a menu or the console suspends the sampler mid-hold:
## the key is released while suspended, and the first command after the sampler is given back must not carry it (no stuck input).
func _held_roles_release() -> void:
	var keys := FcBindings.make()
	for row in keys.rows:
		keys.apply_row(row, str(row["default"]))
	var roles := {"sprint": GSFpsCommand.BUTTON_SPRINT, "crouch": GSFpsCommand.BUTTON_CROUCH, "walk": GSFpsCommand.BUTTON_WALK, "jump": GSFpsCommand.BUTTON_JUMP}
	for role: String in roles:
		var bit: int = roles[role]
		var sampler := GSFpsSampler.new(FcPlayer.fc_tunables())
		var action: StringName = sampler.actions[role]
		Input.action_press(&"gs_fps_forward")
		Input.action_press(action)
		_check(sampler.sample(STEP).is_pressed(bit), "%s is on while held" % role)
		sampler.suspended = true
		var neutral := sampler.sample(STEP)
		_check(neutral.buttons == 0 and neutral.move == Vector2.ZERO, "%s: a suspended sampler is neutral while held" % role)
		Input.action_release(action)
		sampler.suspended = false
		sampler.sample(STEP)
		var after := sampler.sample(STEP)
		_check(not after.is_pressed(bit), "%s: released while a menu was open stays off when it closes" % role, "buttons %d" % after.buttons)
		Input.action_release(&"gs_fps_forward")
	# A press and release inside one frame gives one command at most, never a stuck bit.
	var quick := GSFpsSampler.new(FcPlayer.fc_tunables())
	var press := InputEventKey.new()
	press.physical_keycode = KEY_SHIFT
	press.keycode = KEY_SHIFT
	press.pressed = true
	quick.handle_event(press)
	var one := quick.sample(STEP)
	var two := quick.sample(STEP)
	_check(not two.is_pressed(GSFpsCommand.BUTTON_SPRINT), "a latched press reaches one command only", "%d then %d" % [one.buttons, two.buttons])


## C and Ctrl both duck and slide. A row that only acts in a vehicle seat does not take C away; any other row given C does.
func _duck_keys() -> void:
	var keys := FcBindings.make()
	_check(FcBindings.slide_takes_c(keys, null), "C slides on the default keys")
	for row in keys.rows:
		keys.apply_row(row, str(row["default"]))
	var ctrl := InputEventKey.new()
	ctrl.physical_keycode = KEY_CTRL
	ctrl.ctrl_pressed = true
	ctrl.pressed = true
	_check(InputMap.event_is_action(ctrl, FcBindings.DUCK), "Ctrl ducks on the default keys")
	keys.row_for_action(FcBindings.WEAPON_LAST)["default"] = "C"
	_check(not FcBindings.slide_takes_c(keys, null), "another row on C takes it from Duck")


func _run() -> void:
	_duck_keys()
	_shift_sprints()
	_release_stops_sprint()
	_held_roles_release()
	if ClassDB.class_exists(&"GSSimHullWorld"):
		var brun := _batched(0)
		var bsprint := _batched(GSFpsCommand.BUTTON_SPRINT)
		_check(bsprint > brun * 1.15, "sprint beats run through the server's batch", "%.2f vs %.2f" % [bsprint, brun])
		var bafter := _batched(GSFpsCommand.BUTTON_SPRINT, 60)
		_check(absf(bafter - brun) < brun * 0.03, "speed falls back to a run after release through the server's batch", "%.2f vs run %.2f" % [bafter, brun])
	print("fc: sprint is faster than a run")
	for native: bool in [false, true]:
		for rewrite: bool in [false, true]:
			var run := _speed(native, 0, rewrite)
			var sprint := _speed(native, GSFpsCommand.BUTTON_SPRINT, rewrite)
			_check(sprint > run * 1.15, "sprint beats run (native %s, rewrites %s)" % [native, rewrite], "%.2f vs %.2f" % [sprint, run])
	_report()
	get_tree().quit(0 if _failed == 0 else 1)

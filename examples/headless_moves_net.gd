extends "headless_lossy.gd"

## Every movement state of A as B's copy of A draws it: stand, crouch, crouch walk, run, sprint, slide, jump, land, a wall
## run along a wall on either side, a ladder and water. A's commands go to a real server over a real ENet client, and B's
## figure is posed from what B was sent. Walk and run cycles themselves are not judged here.
const MOVES_SECTIONS := 3
const START := Vector3(-18.0, 0.1, -18.0)
## [ticks at 66 Hz, forward, buttons], run in order from [member _move_from].
const PHASES: Array = [
	[66, 0.0, 0],
	[66, 0.0, GSFpsCommand.BUTTON_CROUCH],
	[66, 1.0, GSFpsCommand.BUTTON_CROUCH],
	[66, 1.0, 0],
	[80, 1.0, GSFpsCommand.BUTTON_SPRINT],
	[33, 1.0, GSFpsCommand.BUTTON_SPRINT | GSFpsCommand.BUTTON_CROUCH],
	[66, 0.0, 0],
	[8, 0.0, GSFpsCommand.BUTTON_JUMP],
	[90, 0.0, 0],
]

var _move_from := -1
var _copy: FcPlayer = null
var _seen: Dictionary = {}


func _run() -> void:
	print("game-fatal-contact: A's movement states on B's screen")
	GSPaths.remove_tree(DATA)
	Engine.physics_ticks_per_second = TICK_RATE
	if await _boot():
		if await _connect_everyone():
			await _measured(_test_moves_seen)
	await _teardown()
	GSPaths.remove_tree(DATA)
	_report_sections(_entered, _completed, MOVES_SECTIONS, -1)


func _command_a(tick: int) -> GSFpsCommand:
	if _move_from < 0:
		return super(tick)
	var move := GSFpsCommand.new()
	move.yaw = -90.0
	var at := tick - _move_from
	for phase in PHASES:
		var length := _t66(phase[0])
		if at >= 0 and at < length:
			move.move = Vector2(0.0, phase[1])
			move.buttons = phase[2]
			break
		at -= length
	return move


## Draws B's copy of A for [param seconds] and notes what its figure was told and what it chose.
func _watch(seconds: float, server_a: FcPlayer) -> void:
	var until := Engine.get_physics_frames() + int(seconds * Engine.physics_ticks_per_second)
	while Engine.get_physics_frames() < until:
		await get_tree().physics_frame
		_copy.present(1.0 / Engine.physics_ticks_per_second)
		var motion: Dictionary = _copy._figure_motion
		var state: StringName = _copy.figure.state
		_seen[state] = true
		_seen[_copy.figure.clip] = true
		if bool(motion.get("sprinting", false)):
			_seen["sprinting"] = true
		elif state == GSPlayerAnimState.RUN:
			_seen["plain run"] = true
		var drawn := _copy.controller.state
		if drawn.is_wall_running() and server_a.controller.state.is_wall_running() and bool(motion.get("wall_running", false)):
			_seen["wall"] = true
			if drawn.wall_normal.dot(server_a.controller.state.wall_normal) > 0.9:
				_seen["wall side"] = true


func _test_moves_seen() -> void:
	_section("every movement state, on another player's screen")
	var a: Dictionary = _clients["A"]
	var net: GSNetManager = a["net"]
	var session := int(a["session"])
	var server_a := _game.player_for(session)
	var own: FcPlayer = (a["game"] as FcGame).player_for(session)
	_copy = (_clients["B"]["game"] as FcGame).player_for(session)
	if not _check(server_a != null and own != null and _copy != null, "A is on the server, on A and on B"):
		_done()
		return
	if _copy.body_mesh == null:
		_copy.attach_body_mesh(Color.WHITE)
	if _copy.figure == null:
		_copy.figure = GSHumanoidFigure.new()
		_copy.body_mesh.add_child(_copy.figure)
		_copy.figure.build(null)
	_check(_copy.mirrored, "B's copy of A is drawn from the wire")

	# On the ground: the phases, from one spot.
	_wall_idle = true
	_wall_from = -1
	for _i in range(2):
		server_a.controller.teleport(START, -90.0, 0.0)
		await _wait_game(0.75)
	_seen = {}
	_move_from = net.clock.input_tick() + 4
	var total := 0
	for phase in PHASES:
		total += int(phase[0])
	await _watch(total / 66.0 + 0.5, server_a)
	_move_from = -1
	for state: StringName in [GSPlayerAnimState.IDLE, GSPlayerAnimState.CROUCH_IDLE, GSPlayerAnimState.CROUCH_WALK,
			GSPlayerAnimState.RUN, GSHumanoidClips.SLIDE, GSPlayerAnimState.JUMP, GSPlayerAnimState.FALL, GSPlayerAnimState.LAND]:
		_check(_seen.has(state), "B saw A %s" % state, str(_seen.keys()))
	_check(_seen.has("sprinting"), "B saw A's sprint as a sprint", str(_seen.keys()))
	_check(_seen.has("plain run"), "and A's run as a run", str(_seen.keys()))

	# Wall runs, one with the wall on each side. The wall is not on the wire: the copy finds it with rays against the
	# drawn level, which a client has and a headless run has to add.
	add_child(_game.map.to_scene())
	var _dash_on := _server.console.set_cvar("fc_dash", "1")
	var _auto_off := _server.console.set_cvar("fc_wall_run_auto", "0")
	await _moves_told(own)
	_wall_hold_sprint = true  # A wall run needs sprint held (fc_wall_run_sprint).
	for z: float in [-23.6, 23.6]:
		_seen = {}
		for attempt in range(3):
			_wall_from = -1
			for _i in range(2):
				server_a.controller.teleport(Vector3(-7.0, 0.1, z), -90.0, 0.0)
				await _wait_game(0.75)
			_wall_from = net.clock.input_tick() + 4
			await _watch(2.0, server_a)
			if _seen.has("wall"):
				break
		_wall_from = -1
		_check(_seen.has("wall"), "B saw A run the wall at z %.0f" % z, str(_seen.keys()))
		_check(_seen.has("wall side"), "with the wall on the side it is on (z %.0f)" % z, str(_seen.keys()))

	await _watch_ladder_and_water(server_a, own)
	_done()


## dm_box has neither a ladder nor water, so the volume is put round A on both ends that simulate it.
func _watch_ladder_and_water(server_a: FcPlayer, own: FcPlayer) -> void:
	for kind: String in ["ladder", "swim"]:
		for _i in range(2):
			server_a.controller.teleport(START, -90.0, 0.0)
			await _wait_game(0.5)
		var box: Array[AABB] = [AABB(START - Vector3(3, 1, 3), Vector3(6, 6, 6))]
		# A ladder lets go of somebody standing on the floor, as it should: the climber is held off it.
		var at := START + Vector3.UP * (1.5 if kind == "ladder" else 0.0)
		for player: FcPlayer in [server_a, own]:
			player.controller.teleport(at, -90.0, 0.0)
			(player.ladder if kind == "ladder" else player.swim).volumes = box
			player.state_row.gate_moved()
			# Set, not walked into: dm_box has no map mechanics, which is what enters either mode on a map that does.
			var mode: int = (player.ladder if kind == "ladder" else player.swim).mode_id
			player.controller.motor.set_mode(player.controller.state, mode)
		_seen = {}
		await _watch(1.5, server_a)
		var want: StringName = GSPlayerAnimState.CLIMB if kind == "ladder" else GSPlayerAnimState.SWIM
		_check(_seen.has(want), "B saw A's %s" % want, str(_seen.keys()))
		for player: FcPlayer in [server_a, own]:
			player._use_map_volumes()
		await _watch(0.5, server_a)

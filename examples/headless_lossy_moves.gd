extends "headless_lossy.gd"

## Every movement state as another player sees it: a real server and two real ENet clients, A driven through the states and
## read off B's copy of A (the figure B would draw), never off the server's own body.

const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
const MOVE_SECTIONS := 3
## Ticks A holds still before each script, for the teleport to reach everybody.
const SETTLE_SECONDS := 0.75

## The phase A's commands come from, and the input tick it began on (-1: hold still at [member _hold_yaw]).
var _phase := ""
var _phase_from := -1
var _hold_yaw := INF
## What B's copy of A showed, per phase: {frames, states, clips, wall_dot_min, lean_min, lean_max, modes}.
var _shown := {}
var _watching := ""


func _run() -> void:
	print("game-fatal-contact: another player's movement states over a real server and real ENet clients")
	GSPaths.remove_tree(DATA)
	Engine.physics_ticks_per_second = TICK_RATE
	if await _boot():
		if await _connect_everyone():
			await _measured(_test_moves_reach_b)
	await _teardown()
	GSPaths.remove_tree(DATA)
	_report_sections(_entered, _completed, MOVE_SECTIONS, -1)


func _command_a(tick: int) -> GSFpsCommand:
	if _hold_yaw == INF:
		return super(tick)
	var move := GSFpsCommand.new()
	move.yaw = _hold_yaw
	var k := tick - _phase_from
	if _phase_from < 0 or k < 0:
		return move
	move.move = Vector2(0.0, 1.0)
	match _phase:
		"slide":
			move.buttons = GSFpsCommand.BUTTON_SPRINT | (GSFpsCommand.BUTTON_CROUCH if k >= _t66(50) else 0)
		"crouch":
			move.move = Vector2.ZERO
			move.buttons = GSFpsCommand.BUTTON_CROUCH
		"crouch walk":
			move.buttons = GSFpsCommand.BUTTON_CROUCH
		"jump":
			move.buttons = GSFpsCommand.BUTTON_JUMP if k % _t66(80) == 10 else 0
		"crouch jump":
			move.buttons = (GSFpsCommand.BUTTON_JUMP if k % _t66(80) == 10 else 0) \
				| (GSFpsCommand.BUTTON_CROUCH if k % _t66(80) in range(14, 50) else 0)
		"dash":
			move.buttons = GSFpsCommand.BUTTON_SPRINT if k == _t66(20) else 0
		"launch":
			move.buttons = GSFpsCommand.BUTTON_USER_0 if k == _t66(20) else 0
		"wall jump":
			# Onto the wall, then jump off it.
			if k == _t66(12) or k == _t66(45):
				move.buttons = GSFpsCommand.BUTTON_JUMP
			elif k == _t66(15):
				move.buttons = GSFpsCommand.BUTTON_SPRINT
		"wall left", "wall right":
			if k > _t66(75):
				move.move = Vector2.ZERO
			if k == _t66(12):
				move.buttons = GSFpsCommand.BUTTON_JUMP
			elif k == _t66(15):
				move.buttons = GSFpsCommand.BUTTON_SPRINT
	return move


## Drives A through [param phase] from [param at] facing [param yaw] while B's copy of A is presented and recorded.
func _drive_phase(phase: String, at: Vector3, yaw: float, seconds: float) -> Dictionary:
	var a: Dictionary = _clients["A"]
	_phase = phase
	_phase_from = -1
	_hold_yaw = yaw
	for _i in range(2):
		_game.player_for(int(a["session"])).controller.teleport(at, yaw, 0.0)
		await _wait_game(SETTLE_SECONDS)
	_shown[phase] = {"frames": 0, "states": {}, "clips": {}, "modes": {}, "leans": [], "walls": [], "speed": 0.0, "poses": {}}
	_watching = phase
	_phase_from = (a["net"] as GSNetManager).clock.input_tick() + 4
	await _wait_game(seconds)
	_watching = ""
	_phase_from = -1
	return _shown[phase]


func _process(delta: float) -> void:
	super(delta)
	if not _driving or not _clients.has("B") or _clients["B"].get("net") == null or not _clients.has("A"):
		return
	(_clients["B"]["net"] as GSNetManager).interpolate_frame()
	var seen: FcPlayer = (_clients["B"]["game"] as FcGame).player_for(int(_clients["A"]["session"]))
	if seen == null:
		return
	seen.present(delta)
	if _watching == "" or seen.figure == null:
		return
	var row: Dictionary = _shown[_watching]
	var state := seen.controller.state
	row["frames"] += 1
	if _game.player_for(int(_clients["A"]["session"])).controller.state.is_sliding():
		row["server_slides"] = int(row.get("server_slides", 0)) + 1
	_count(row["states"], seen.figure.state)
	var moving: Object = seen.figure.get("move_pose")
	if moving != null and float(moving.get("weight")) > 0.5:
		_count(row["poses"], moving.get("kind"))
	_count(row["clips"], seen.figure.clip)
	_count(row["modes"], state.mode)
	if state.is_wall_running():
		_count(row["modes"], &"wall")
	if state.crouch_fraction > 0.5:
		_count(row["modes"], &"crouch")
	row["speed"] = maxf(row["speed"], Vector2(state.velocity.x, state.velocity.z).length())
	if state.mode == GSFpsState.Mode.AIR and state.crouch_fraction > 0.5 and seen.figure.clip != &"crouch":
		row["upright"] = int(row.get("upright", 0)) + 1
	if state.is_wall_running():
		row["walls"].append(state.wall_normal)
		row["leans"].append(seen.body_motion.body_roll() if seen.body_motion != null else 0.0)


func _count(into: Dictionary, key: Variant) -> void:
	into[key] = int(into.get(key, 0)) + 1


func _test_moves_reach_b() -> void:
	_section("each movement state on another player's figure")
	var a: Dictionary = _clients["A"]
	var session := int(a["session"])
	var seen: FcPlayer = (_clients["B"]["game"] as FcGame).player_for(session)
	# The harness has no client to dress the players it is told of.
	if seen != null and seen.body_mesh == null:
		seen.attach_body_mesh(Color.WHITE, seen.avatar)
	if not _check(seen != null and seen.figure != null, "B has a figure for A"):
		_done()
		return
	# A drawing client has the level's own colliders, which is where the wall probe looks; the harness draws no level.
	(_clients["B"]["game"] as FcGame).add_child((_clients["B"]["game"] as FcGame).map.to_scene())
	_server.console.set_cvar("fc_dash", "1")
	_server.console.set_cvar("fc_wall_run_auto", "0")
	_server.console.set_cvar("fc_launch", "1")
	_server.console.set_cvar("fc_wall_jump", "1")
	await _moves_told((a["game"] as FcGame).player_for(session))
	await _drive_phase("slide", Vector3(-15.0, 0.1, -18.0), -90.0, 2.5)
	await _drive_phase("crouch", Vector3(0.0, 0.1, -18.0), -90.0, 1.0)
	await _drive_phase("crouch walk", Vector3(-7.0, 0.1, -18.0), -90.0, 1.5)
	await _drive_phase("jump", Vector3(-15.0, 0.1, -18.0), -90.0, 2.5)
	await _drive_phase("crouch jump", Vector3(-15.0, 0.1, -18.0), -90.0, 2.5)
	await _drive_phase("wall left", Vector3(-7.0, 0.1, -23.6), -90.0, 1.6)
	await _drive_phase("wall right", Vector3(7.0, 0.1, -23.6), 90.0, 1.6)
	await _drive_phase("dash", Vector3(-7.0, 0.1, -18.0), -90.0, 1.0)
	await _drive_phase("launch", Vector3(-15.0, 0.1, -18.0), -90.0, 2.0)
	await _drive_phase("wall jump", Vector3(-7.0, 0.1, -23.6), -90.0, 1.6)
	var mech := FcMapMechanics.new()
	mech.ladders.append(AABB(Vector3(-1.0, 0.0, -18.5), Vector3(0.3, 5.0, 1.0)))
	await _with_volumes(mech, "ladder", Vector3(-2.0, 0.1, -18.0), -90.0, 1.8)
	mech = FcMapMechanics.new()
	mech.water.append(AABB(Vector3(-10.0, -1.0, -22.0), Vector3(20.0, 5.0, 8.0)))
	await _with_volumes(mech, "swim", Vector3(-7.0, 1.0, -18.0), -90.0, 1.8)
	for phase: String in _shown:
		var row: Dictionary = _shown[phase]
		var leans: Array = row["leans"]
		print("  %-12s %3d frames, top %.1f m/s | mode %s | state %s | clip %s | pose %s%s" % [phase, row["frames"], row["speed"], row["modes"],
			row["states"], row["clips"], row["poses"], "" if leans.is_empty() else " | lean %.1f..%.1f wall %s" % [leans.min(), leans.max(), row["walls"][-1]]])
	_hold_yaw = INF
	_judge()
	_done()


## Each state reached B's figure as its own clip, and each wall run knows which side its wall is on.
func _judge() -> void:
	for want: Array in [["slide", "ual_slide"], ["crouch", "crouch"], ["crouch walk", "crouch_walk"], ["jump", "jump"], ["jump", "fall"],
			["crouch jump", "crouch"], ["ladder", "climb"], ["swim", "swim"]]:
		var clips: Dictionary = _shown[want[0]]["clips"]
		_check(int(clips.get(want[1], 0)) >= 5, "%s draws the %s clip on the other player's screen" % want, str(clips))
	_check(int(_shown["crouch jump"].get("upright", 0)) <= 2, "a player crouched in the air is not drawn standing", "%d frames" % int(_shown["crouch jump"].get("upright", 0)))
	_check(int(_shown["slide"].get("server_slides", 0)) >= 5, "A slid on the server, or the slide row above says nothing")
	for want: Array in [["dash", &"dash"], ["launch", &"launch"], ["wall jump", &"wall_jump"]]:
		var poses: Dictionary = _shown[want[0]]["poses"]
		_check(int(poses.get(want[1], 0)) >= 3, "%s: the other player's figure takes the %s pose" % want, str(poses))
	for phase: String in ["wall left", "wall right"]:
		var row: Dictionary = _shown[phase]
		var walls: Array = row["walls"]
		_check(walls.size() >= 10, "%s: B's copy runs on the wall" % phase, "%d frames" % walls.size())
		_check(walls.all(func(n: Vector3) -> bool: return n.dot(Vector3.BACK) > 0.9), "%s: B's copy knows the wall it is on" % phase, str(walls.slice(0, 3)))
	var left: Array = _shown["wall left"]["leans"]
	var right: Array = _shown["wall right"]["leans"]
	if not left.is_empty() and not right.is_empty():
		_check(float(left[-1]) * float(right[-1]) < 0.0, "the body leans to opposite sides on a left and a right wall", "%.1f and %.1f" % [left[-1], right[-1]])


## [method _drive_phase] with [param mech]'s ladders and water in the server's map and both clients'.
func _with_volumes(mech: FcMapMechanics, phase: String, at: Vector3, yaw: float, seconds: float) -> void:
	var games: Array[FcGame] = [_game, _clients["A"]["game"], _clients["B"]["game"]]
	var before: Array = []
	for g in games:
		before.append(g.map.mechanics)
		g.map.mechanics = mech
		for p: FcPlayer in g.players():
			p._use_map_volumes()
	await _drive_phase(phase, at, yaw, seconds)
	for i in games.size():
		games[i].map.mechanics = before[i]
		for p: FcPlayer in games[i].players():
			p._use_map_volumes()

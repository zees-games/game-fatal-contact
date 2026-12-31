extends "real_match_avatars.gd"

## Films bots dying in a real match, one clip per way of dying: f and o = two cameras round the body (docs/real-match-review.md "Deaths").
## DEATHMATCH lines: per clip, what met the floor first, how far joints opened and turned, and how the body ended.
## The killview and killcam clips film the player's own body in a replay of its death in the air (f = the screen).

const FcContent := preload("../game/fc_content.gd")
const Meter := preload("ragdoll_motion_meter.gd")
const CASES := "stand,run,jump,drop,stairs,killview,killcam"
const CL_FRAMES := 60
const DROP_METRES := 0.6
## Frames filmed of a replay, and how long one may take to start.
const REPLAY_FRAMES := 90
const REPLAY_WAIT := 6.0
## Physics steps played before the shot, so the replay shows nothing older; ends early in a hop.
const REPLAY_LEAD := 320
## A flight's rise over [constant STAIR_RUN] metres of floor, sampled every [constant STAIR_STEP].
const STAIR_RUN := 1.8
const STAIR_STEP := 0.15
const STAIR_RISE := Vector2(0.6, 2.6)
## A part this near the floor (metres) has met it.
const TOUCH := 0.04
const ROLE_NAMES: Array[String] = ["torso", "head", "arm_l", "arm_r", "leg_l", "leg_r", "other", "forearm_l", "forearm_r", "shin_l", "shin_r", "hips"]

var cases: PackedStringArray = CASES.split(",")
var takes := 3
var _ragdoll: GSPlayerRagdoll = null
var _seen: Dictionary = {}
# Where the filmed bot dies: another bot's body falling meanwhile is not the clip's.
var _dies_at := Vector3.INF
var _step_joints: Dictionary = {}
var _meter: Meter = null
var _rows := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size() - 1:
		if args[i] == "--cases":
			cases = args[i + 1].split(",", false)
		elif args[i] == "--takes":
			takes = maxi(int(args[i + 1]), 1)
	_rows = args.has("--rows")
	super._initialize()


func _run() -> void:
	var _scratch := FcPresentation.use_scratch_settings("real_match_deaths")
	var clips_made := 0
	await _boot("default")
	for map_id in maps:
		if not await _enter(map_id, modes[0]):
			errors += 1
			continue
		_prepare_capture()
		_outside_skips_own_hands(client.get("player"))
		var _c: int = client.ragdolls.spawned.connect(_on_body)
		var item := "%s_%s" % [map_id, modes[0]]
		for case in cases:
			if case == "eyes":
				for take in takes:
					await _eyes_clip(item, take)
					clips_made += 1
				continue
			if case == "killview" or case == "killcam":
				await _replay_clip(item, case)
				clips_made += 1
				continue
			for take in takes:
				await _death_clip(item, case, take)
				clips_made += 1
	print("VISUALQA_DONE %d clips, %d errors" % [clips_made, errors])
	quit(1 if errors > 0 else 0)


func _on_body(made: GSPlayerRagdoll) -> void:
	if _ragdoll == null and _dies_at != Vector3.INF and made.centre().distance_to(_dies_at) < 3.0:
		_ragdoll = made
		if _meter == null:
			_meter = Meter.new()
			root.add_child(_meter)
		_meter.watch(made)


func _physics_process(_delta: float) -> bool:
	if _ragdoll != null and is_instance_valid(_ragdoll):
		_measure(_ragdoll)
		_meter.before_step()
	return false


## The level's floor under [param at], or INF.
func _floor_y(at: Vector3, deep: float = 6.0) -> float:
	var query := PhysicsRayQueryParameters3D.create(at, at + Vector3.DOWN * deep, client._level_mask())
	var hit := root.world_3d.direct_space_state.intersect_ray(query)
	return (hit.position as Vector3).y if not hit.is_empty() else INF


func _roomy_live_bot() -> Node:
	for attempt in 60:
		var best: Node = null
		var best_room := 0.0
		for b: Variant in (client.get(&"_bots") as Dictionary).values():
			if b == null or not is_instance_valid(b) or not b.is_alive() or b.get(&"figure") == null or not _on_foot(b):
				continue
			var room := _room(b as Node3D)
			if room > best_room:
				best_room = room
				best = b
		if best != null:
			return best
		await _seconds(0.5)
	return null


## A spot on a flight of stairs near the match's bots: [feet, heading down it], empty when the level has none.
func _find_stairs() -> Array:
	var spots: Array[Vector3] = []
	for b: Variant in (client.get(&"_bots") as Dictionary).values():
		if b != null and is_instance_valid(b):
			spots.append((b as Node3D).global_position)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for attempt in 24000:
		var from := spots[attempt % spots.size()] + Vector3(rng.randf_range(-20, 20), rng.randf_range(1.8, 4.5), rng.randf_range(-20, 20))
		var h := rng.randf_range(0.0, TAU)
		var way := Vector3(sin(h), 0.0, cos(h))
		var top := _floor_y(from)
		if top == INF:
			continue
		var last := top
		var steps := 0
		var good := true
		for k in range(1, int(STAIR_RUN / STAIR_STEP) + 1):
			var y := _floor_y(from + way * STAIR_STEP * float(k))
			if y == INF or y > last + 0.02 or last - y > 0.55:
				good = false
				break
			steps += int(last - y > 0.08)
			last = y
		if good and steps >= 2 and top - last > STAIR_RISE.x and top - last < STAIR_RISE.y:
			return [Vector3(from.x, top + 0.02, from.z), way]
	return []


func _yaw_along(way: Vector3) -> float:
	return atan2(-way.x, -way.z)


## Has [param bot] doing [param case] and leaves it at the instant to be shot.
func _set_up(bot: Node, case: String) -> bool:
	var state: Object = bot.controller.state
	var way := -(bot as Node3D).global_basis.z
	match case:
		"stand":
			for i in 40:
				state.velocity = Vector3.ZERO
				await physics_frame
		"run", "jump", "drop":
			for i in 300:
				var flat := Vector2(state.velocity.x, state.velocity.z)
				if flat.length() > 3.5 and state.is_grounded():
					break
				await physics_frame
			if not bot.is_alive() or Vector2(state.velocity.x, state.velocity.z).length() < 3.0:
				return false
			var speed: Vector3 = state.velocity
			if case == "jump":
				state.velocity.y = 5.0
				state.mode = GSFpsState.Mode.AIR
				for i in 14:
					await physics_frame
			elif case == "drop":
				var at: Vector3 = state.position + Vector3.UP * DROP_METRES
				bot.controller.teleport(at, _yaw_along(speed), 0.0)
				state.velocity = Vector3(speed.x, 0.0, speed.z)
				await physics_frame
		"stairs":
			var spot := _find_stairs()
			if spot.is_empty():
				return false
			way = spot[1]
			bot.controller.teleport(spot[0], _yaw_along(way), 0.0)
			for i in 6:
				state.velocity = way * 4.0
				await physics_frame
	return bot.is_alive()


func _shoot(killer: Node, victim: Node) -> void:
	var damage := GSDamage.make(killer.player_id, victim.player_id, 1000.0, client.game.combat.damage_type(FcContent.DAMAGE_BULLET))
	damage.weapon_id = &"smg"
	damage.tick = client.game.current_tick()
	client.game.combat.apply_damage(damage)


func _death_clip(item: String, case: String, take: int, tries: int = 3) -> void:
	if not await _live(LIVE_WAIT):
		errors += 1
		return
	client.player.health.invulnerable = true
	var clip := "%s_%d" % [case, take]
	var bot := await _roomy_live_bot()
	if bot == null:
		errors += 1
		printerr("real_match_deaths: %s: no living bot" % clip)
		return
	bot.health.invulnerable = true
	if not await _set_up(bot, case):
		errors += 1
		printerr("real_match_deaths: %s: the bot never got there" % clip)
		return
	bot.health.invulnerable = false
	var state: Object = bot.controller.state
	var before: Vector3 = state.velocity
	var above: float = state.position.y - _floor_y(state.position + Vector3.UP * 0.4)
	_ragdoll = null
	_seen = {"first": "", "first_s": 0.0, "first_up": 1.0, "lift": above, "open": 0.0, "bend": 0.0, "spin": 0.0, "snap": 0.0, "steps": 0}
	_step_joints.clear()
	_dies_at = state.position
	_shoot(client.player, bot)
	for i in 40:
		if _ragdoll != null:
			break
		await physics_frame
	_dies_at = Vector3.INF
	if _ragdoll == null and bot.is_alive() and tries > 1:
		# The shot did not count (a bot just back is still guarded): film the take again.
		await _death_clip(item, case, take, tries - 1)
		return
	if _ragdoll == null:
		errors += 1
		printerr("real_match_deaths: %s: no body fell (alive %s, figure %s)" % [clip, bot.is_alive(), bot.get(&"figure")])
		return
	var body := _ragdoll
	var dir := "%s/%s/_frames/%s" % [out_dir, item, clip]
	DirAccess.make_dir_recursive_absolute(dir)
	var heading := atan2(before.x, before.z) + PI * 0.5
	for i in CL_FRAMES:
		if not is_instance_valid(body):
			break
		_aim_body(body, heading)
		await RenderingServer.frame_post_draw
		_save(dir, "f", i, behind_view)
		_save(dir, "o", i, overview_view)
	if is_instance_valid(body):
		_report(item, clip, body, before)
	_ragdoll = null


## The screen of the player's own death seen from its own head (fc_death_eyes), killed on its feet by an enemy a few
## metres ahead with two team-mates standing by (run in a team mode); odd takes are headshots, for the head that comes off.
func _eyes_clip(item: String, take: int) -> void:
	if not await _live(LIVE_WAIT):
		errors += 1
		return
	var me: Node = client.player
	var mates: Array[Node] = []
	var enemy: Node = null
	for other: Node in client.game.players():
		if other == me or not other.is_alive():
			continue
		if other.team == me.team and mates.size() < 2:
			mates.append(other)
		elif other.team != me.team and enemy == null:
			enemy = other
	if enemy == null or mates.is_empty():
		errors += 1
		printerr("real_match_deaths: eyes_%d: needs a team mode with a living enemy and team-mate (%d mates)" % [take, mates.size()])
		return
	var spot: Node = await _roomy_live_bot()
	if spot == null:
		errors += 1
		return
	var at: Vector3 = (spot as Node3D).global_position
	var way := -(spot as Node3D).global_basis.z * Vector3(1, 0, 1)
	way = way.normalized()
	var side := way.cross(Vector3.UP)
	var places: Array = [[enemy, at + way * 5.0, -way], [mates[0], at + way * 2.5 + side * 1.2, -way]]
	if mates.size() > 1:
		places.append([mates[1], at + way * 3.0 - side * 1.4, -way])
	me.health.invulnerable = true
	var hold := func() -> void:
		for place: Array in places:
			if place[0].is_alive():
				place[0].health.invulnerable = true
				place[0].controller.teleport(place[1], _yaw_along(place[2]), 0.0)
	for i in 40:
		hold.call()
		if i < 20:
			me.controller.teleport(at + Vector3.UP * 0.1, _yaw_along(way), -0.1)
		await physics_frame
	me.health.invulnerable = false
	var damage := GSDamage.make(enemy.player_id, me.player_id, 1000.0, client.game.combat.damage_type(FcContent.DAMAGE_BULLET))
	damage.weapon_id = &"smg"
	damage.tick = client.game.current_tick()
	if take % 2 == 1:
		damage.hit_group = GSHitGroup.HEAD
	var dir := "%s/%s/_frames/eyes_%d" % [out_dir, item, take]
	DirAccess.make_dir_recursive_absolute(dir)
	client.game.combat.apply_damage(damage)
	for i in CL_FRAMES:
		hold.call()
		await RenderingServer.frame_post_draw
		_save(dir, "f", i, root)
	print("DEATHMATCH " + JSON.stringify({"item": item, "clip": "eyes_%d" % take, "eyes": client.get(&"_death_eyes") != null}))
	await _seconds(6.0)


func _aim_body(body: GSPlayerRagdoll, heading: float) -> void:
	var middle := body.centre()
	behind_camera.global_position = _clear_spot(middle, heading, 2.6, 0.7, middle, Vector3.INF)
	behind_camera.look_at(middle)
	overview_camera.global_position = _clear_spot(middle, heading + PI * 0.6, 2.6, 1.2, middle, Vector3.INF)
	overview_camera.look_at(middle)


func _corner_low(part: Object) -> Vector3:
	var frame: Transform3D = part.body.global_transform
	var half: Vector3 = part.size * 0.5
	var low := Vector3(0.0, INF, 0.0)
	for k in 8:
		var at: Vector3 = frame * (part.local_centre + Vector3(half.x if k & 1 else -half.x, half.y if k & 2 else -half.y, half.z if k & 4 else -half.z))
		if at.y < low.y:
			low = at
	return low


## One physics step of the fall into [member _seen]. "open" is how far any joint's two halves stood apart (metres), "bend" and
## "spin" the fastest a joint and the trunk turned (rad/s), "snap" the most any part turned in one step (degrees).
func _measure(body: GSPlayerRagdoll) -> void:
	_seen.steps += 1
	var parts: Array = body.get(&"_parts")
	var trunk: RigidBody3D = null
	for part: Object in parts:
		var rigid := part.body as RigidBody3D
		if rigid == null:
			continue
		if trunk == null:
			trunk = rigid
			_seen.spin = maxf(_seen.spin, rigid.angular_velocity.length())
		else:
			_seen.bend = maxf(_seen.bend, (rigid.angular_velocity - trunk.angular_velocity).length())
		var id := rigid.get_instance_id()
		var turn := rigid.global_basis.get_rotation_quaternion()
		if _step_joints.has(id):
			_seen.snap = maxf(_seen.snap, rad_to_deg((_step_joints[id] as Quaternion).angle_to(turn)))
		_step_joints[id] = turn
		var joint := part.joint as Joint3D
		if joint != null and is_instance_valid(joint):
			var a := _body_named(parts, joint.node_a)
			var b := _body_named(parts, joint.node_b)
			if a != null and b != null:
				var here: Vector3 = b.global_transform * (part.joint_local as Transform3D).origin
				if not _step_joints.has(joint):
					_step_joints[joint] = a.global_transform.affine_inverse() * here
				_seen.open = maxf(_seen.open, (a.global_transform * (_step_joints[joint] as Vector3)).distance_to(here))
		if _seen.first == "":
			var low := _corner_low(part)
			if low.y - _floor_y(low + Vector3.UP * 0.4) < TOUCH:
				_seen.first = ROLE_NAMES[int(part.role)]
				_seen.first_s = snappedf(body.age, 0.01)
				_seen.first_up = (parts[0].body as Node3D).global_basis.y.y


## The part body a joint's path names: its bodies are all ragdoll parts.
func _body_named(parts: Array, path: NodePath) -> Node3D:
	if path.is_empty():
		return null
	var wanted := path.get_name(path.get_name_count() - 1)
	for part: Object in parts:
		var node := part.body as Node3D
		if node != null and node.name == wanted:
			return node
	return null


func _report(item: String, clip: String, body: GSPlayerRagdoll, before: Vector3) -> void:
	var parts: Array = body.get(&"_parts")
	var highest := 0.0
	var under := 0.0
	var trunk_up := 0.0
	for part: Object in parts:
		var low := _corner_low(part)
		var gap := low.y - _floor_y(low + Vector3.UP * 0.4)
		if gap < 6.0:
			highest = maxf(highest, gap)
			under = minf(under, gap)
		if int(part.role) == 0:
			trunk_up = (part.body as Node3D).global_basis.y.y
	for key: String in _seen:
		if _seen[key] is float:
			_seen[key] = snappedf(_seen[key], 0.001)
	if _rows:
		print("DEATHMATCH ROWS " + JSON.stringify([item, clip, _meter.rows()]))
	print("DEATHMATCH " + JSON.stringify({"item": item, "clip": clip, "speed": snappedf(Vector2(before.x, before.z).length(), 0.1),
		"rise": snappedf(before.y, 0.1), "seen": _seen, "motion": _meter.summary(), "end": {"above_m": snappedf(highest, 0.01), "under_m": snappedf(under, 0.01),
		"trunk_up": snappedf(trunk_up, 0.01), "state": body.describe()}}))


## The player's own body, shot by a bot while it runs through the air, in the replay of that kill.
func _replay_clip(item: String, clip: String) -> void:
	if not await _live(LIVE_WAIT):
		errors += 1
		return
	var me: Node = client.player
	var killer := await _roomy_live_bot()
	if killer == null:
		errors += 1
		return
	# The killer stands watching from a few metres for a replay's whole length: the replay is drawn through its eyes.
	killer.health.invulnerable = true
	var stand: Vector3 = (killer as Node3D).global_position
	var way := -(killer as Node3D).global_basis.z
	var side := way.cross(Vector3.UP)
	me.controller.teleport(stand + way * 5.0 + Vector3.UP * 0.3, _yaw_along(side), 0.0)
	for i in REPLAY_LEAD:
		if i % 50 == 0:
			me.controller.state.velocity = side * 3.0 * (1.0 if i % 100 == 0 else -1.0) + Vector3.UP * 6.0
			me.controller.state.mode = GSFpsState.Mode.AIR
		killer.controller.teleport(stand, _yaw_along(((me as Node3D).global_position - stand) * Vector3(1, 0, 1)), 0.0)
		await physics_frame
	me.health.invulnerable = false
	_shoot(killer, me)
	var host: GSKillcamHost = client.killcam
	if clip == "killcam":
		await _seconds(0.3)
		host.winner = null
		var _started := host.match_ended()
	var waited := 0.0
	while waited < REPLAY_WAIT and GSSimCrowdLook.replay_lens(client) == null:
		await _seconds(0.05)
		waited += 0.05
	var dir := "%s/%s/_frames/%s" % [out_dir, item, clip]
	DirAccess.make_dir_recursive_absolute(dir)
	var air := 0
	var running: Array[int] = []
	var clips_seen: Dictionary = {}
	var filmed := 0
	for i in REPLAY_FRAMES:
		await RenderingServer.frame_post_draw
		if GSSimCrowdLook.replay_lens(client) == null:
			break
		filmed += 1
		_save(dir, "f", i, root)
		var figure: Node3D = me.figure
		if figure == null or not figure.is_visible_in_tree():
			continue
		var feet := figure.global_position
		if feet.y - _floor_y(feet + Vector3.UP * 0.4) > 0.35:
			air += 1
			var name_of := "%s/%s" % [figure.get(&"state"), figure.get(&"clip")]
			clips_seen[name_of] = int(clips_seen.get(name_of, 0)) + 1
			var on_foot := name_of.to_lower()
			if on_foot.contains("run") or on_foot.contains("walk") or on_foot.contains("sprint"):
				running.append(i)
	# One frame is the step from the run into the jump; two in a row are a run in the air.
	var ran := running.any(func(i: int) -> bool: return running.has(i + 1))
	if filmed == 0 or ran:
		errors += 1
	print("DEATHMATCH " + JSON.stringify({"item": item, "clip": clip, "filmed": filmed, "air_frames": air, "running_in_air": running, "clips": clips_seen}))
	host.skip()
	await _seconds(4.0)

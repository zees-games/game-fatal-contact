extends "lossy_base.gd"

const EXPECTED_CHECKS := 28
const MAP := &"dm-morpheus"
const SHOOTER := 9101
const VICTIM := 9102

## A converted map's crates and barrels over a real server and real ENet clients: both ends build the same shapes, no hull
## stays where a prop stood, a shot barrel goes off through the game's own explosion with the shooter's credit, sets off its
## neighbours, a joiner sees them gone and a new round brings them back. Without the map linked it says so and passes.

var _booms: Array[Array] = []


func _ready() -> void:
	GSLog.set_level(GSLog.Level.WARN)
	_run.call_deferred()
	get_tree().create_timer(300.0).timeout.connect(func() -> void:
		print("FAIL: watchdog, the suite took over 300 s")
		get_tree().quit(1))


func _run() -> void:
	print("game-fatal-contact: a map's physics props, a real server and real clients")
	if FcMap.by_id(MAP) == null or not GSPropPhysField.available():
		print("SKIP: %s is not linked here, or the native library has no prop field" % MAP)
		get_tree().quit(0)
		return
	GSPaths.remove_tree(DATA)
	Engine.physics_ticks_per_second = TICK_RATE
	if await _boot():
		var a := await _join("A")
		if _check(a.get("bridge") != null, "a client connects over ENet", str(a.get("error", ""))):
			await _body(a)
	await _teardown()
	GSPaths.remove_tree(DATA)
	_report_sections(_entered, _completed, 6, EXPECTED_CHECKS)


func _join(label: String) -> Dictionary:
	var made := await _connect_client(label, _server.config.effective_enet_port())
	_clients[label] = made
	return made


func _teardown() -> void:
	for label: String in _clients:
		var link: GSClientLink = _clients[label]["link"]
		if is_instance_valid(link):
			link.disconnect_from_server("test over")
	await get_tree().process_frame
	for label: String in _clients:
		(_clients[label]["side"] as Node).queue_free()
	_clients.clear()
	if _relay != null:
		_relay.stop()
	await get_tree().process_frame
	_server.shutdown("test over")
	_server_side.queue_free()
	await get_tree().process_frame


## One process stands in for several machines: a client's copies stand in the server's World3D, so they are taken off every layer.
func _follow(record: Dictionary) -> GSPropPhysField:
	var game: FcGame = record["game"]
	var _moved := game.change_map(FcMap.by_id(MAP))
	if game.map_props == null:
		return null
	var field: GSPropPhysField = game.map_props.field
	for body in field.bodies():
		body.collision_layer = 0
		body.collision_mask = 0
	return field


static func _shapes(body: Node) -> Array:
	var out := []
	for shape: CollisionShape3D in body.find_children("*", "CollisionShape3D", true, false):
		var points: Variant = (shape.shape as BoxShape3D).size if shape.shape is BoxShape3D else (shape.shape as ConvexPolygonShape3D).points
		out.append([shape.transform, points])
	return out


static func _gone(field: GSPropPhysField) -> Array[int]:
	var out: Array[int] = []
	for i in field.bodies().size():
		if field.bodies()[i].is_broken():
			out.append(i)
	return out


## How many hulls a prop replaced are still solid under [param roots].
static func _still_solid(roots: Array) -> int:
	var solid := 0
	for root: Node in roots:
		var replaced := {}
		for hulls: Array in root.get_meta(&"phys_hulls"):
			for points: PackedVector3Array in hulls:
				replaced[points] = true
		for node in root.get_children():
			var shape := node as CollisionShape3D
			if shape != null and not shape.disabled and shape.shape is ConvexPolygonShape3D:
				solid += 1 if replaced.has((shape.shape as ConvexPolygonShape3D).points) else 0
	return solid


func _body(a: Dictionary) -> void:
	_section("both ends build the map's props")
	_check(_game.change_map(FcMap.by_id(MAP)).ok, "the server moves to %s" % MAP)
	# No warmup or countdown: nobody can be hurt in either.
	_game.match_node.rules.warmup_sec = 0.0
	_game.match_node.rules.countdown_sec = 0.0
	if not _check(_game.map_props != null, "the server has its props"):
		return
	var field: GSPropPhysField = _game.map_props.field
	var copy := _follow(a)
	if not _check(copy != null and copy.bodies().size() == field.bodies().size(), "the client has as many", str(field.bodies().size())):
		return
	var unlike := 0
	for i in field.bodies().size():
		unlike += 1 if _shapes(field.bodies()[i]) != _shapes(copy.bodies()[i]) or _shapes(copy.bodies()[i]).is_empty() else 0
	var solid := _still_solid([_game.map.collision_root, (a["game"] as FcGame).map.collision_root])
	_check(unlike == 0, "every prop has the same shape on both ends", "%d differ" % unlike)
	_check(solid == 0, "no hull a prop replaced is still solid", "%d are" % solid)
	_done()

	_section("they stand still until something happens")
	var stood: Array[Vector3] = []
	for body in field.bodies():
		stood.append(body.global_position)
	await _wait_game(3.0)
	var furthest := 0.0
	for i in stood.size():
		furthest = maxf(furthest, stood[i].distance_to(field.bodies()[i].global_position))
	_check(furthest < 0.5, "no prop left its place", "furthest %.3f m" % furthest)
	_check(_gone(field).is_empty() and _gone(copy).is_empty(), "none is broken")
	_done()

	_section("a shot pushes a prop, a barrel goes off")
	var _e := field.exploded.connect(func(id: int, at: Vector3, damage: float, radius: float, _f: float, by: int) -> void:
		_booms.append([id, at, damage, radius, by]))
	_game.combat_feel.ballistics.set(&"enabled", false)
	var _s := _game.add_player(SHOOTER, "Shooter")
	var _v := _game.add_player(VICTIM, "Victim")
	await _until(func() -> bool: return _game.match_node.state == GSMatch.State.LIVE, 12.0)
	await _wait_game(1.0)
	var line := _line_to(field, 0)
	if _check(not line.is_empty(), "the server's trace stops on the cart"):
		var was := field.bodies()[0].global_position
		_shoot(line, 20.0)
		await _wait_game(1.0)
		var now := field.bodies()[0].global_position
		_check((now - was).dot(line[1]) > 0.005, "the cart goes the way of the shot", "%.3f m" % (now - was).dot(line[1]))
		_check(copy.bodies()[0].global_position.distance_to(now) < 0.2, "and the client's follows",
			"%.3f m apart" % copy.bodies()[0].global_position.distance_to(now))
	# 31 and 32 stand under a metre apart: one shot, two explosions.
	line = _line_to(field, 31)
	if not _check(not line.is_empty(), "the server's trace stops on a barrel"):
		return
	var barrel := field.bodies()[31].global_position
	_game.player_for(SHOOTER).spawn(Transform3D(Basis(), barrel - line[1] * 12.0 + Vector3.UP * 0.2), 1)
	_game.player_for(VICTIM).spawn(Transform3D(Basis(), barrel - line[1] * 2.5 + Vector3.UP * 0.2), 1)
	_game.end_spawn_protection(SHOOTER)
	_game.end_spawn_protection(VICTIM)
	var hurt := []
	var _d := _game.combat.damage_applied.connect(func(d: GSDamage) -> void: hurt.append(d))
	_watch_blasts()
	_shoot(line, 200.0)
	var off := await _until(func() -> bool: return _booms.size() >= 2, 12.0)
	print("    explosions (id, at, damage, radius, by): %s" % str(_booms))
	_check(not _booms.is_empty() and int(_booms[0][0]) == 31, "the shot barrel explodes")
	_check(off, "and sets off the one beside it", "%d exploded" % _booms.size())
	_check(not _booms.is_empty() and int(_booms[0][4]) == SHOOTER, "the shooter is who did it")
	_check(hurt.any(func(d: GSDamage) -> bool: return d.get(&"victim") == VICTIM and d.get(&"attacker") == SHOOTER),
		"the explosion hurts who stands there, as the shooter's", "health %s" % str(_game.combat.health_of(VICTIM).health))
	var told := await _until(func() -> bool: return _gone(copy) == _gone(field), RELIABLE_SECONDS)
	_check(told and not _gone(copy).is_empty(), "the client's barrels are gone too", "%s and %s" % [_gone(field), _gone(copy)])
	_done()
	await _afterwards(field, copy)


func _afterwards(field: GSPropPhysField, copy: GSPropPhysField) -> void:
	_section("sv_ballistics bullets, and a joiner")
	_game.combat_feel.ballistics.set(&"enabled", true)
	var line := _line_to(field, 1)
	_booms.clear()
	if _check(not line.is_empty(), "the trace stops on another barrel"):
		_shoot(line, 60.0)
		_check(await _until(func() -> bool: return not _booms.is_empty(), 12.0), "a flown bullet sets it off", str(_booms))
	_game.combat_feel.ballistics.set(&"enabled", false)
	var b := await _join("B")
	if _check(b.get("bridge") != null, "a second client joins", str(b.get("error", ""))):
		var late := _follow(b)
		await _until(func() -> bool: return late != null and _gone(late) == _gone(field), RELIABLE_SECONDS)
		_check(late != null and _gone(late) == _gone(field), "and finds the same barrels gone", str(_gone(field)))
	_done()

	_section("a new round, and another map")
	_game.map_props.reset()
	_check(_gone(field).is_empty(), "every prop is back on the server")
	_check(await _until(func() -> bool: return _gone(copy).is_empty(), RELIABLE_SECONDS), "and on the client", str(_gone(copy)))
	_check(_game.change_map(FcMap.dm_box()).ok and _game.map_props == null, "a map without props has none")
	await _wait_game(0.5)
	_done()


## Says what became of each explosion: who it reached, what was refused and why, and where the victim stood.
func _watch_blasts() -> void:
	var _r := _game.combat.shot_refused.connect(func(shot: GSShot, why: String) -> void:
		print("    refused shot %s: %s" % [shot.weapon_id, why]))
	var _s := _game.combat.shot_resolved.connect(func(shot: GSShot) -> void:
		if shot.weapon_id != &"barrel":
			return
		var near := _game.combat.hitboxes_of(VICTIM).closest_point(shot.impacts[0])
		print("    blast at %s, victim's nearest point %s, in sight %s, protected %s" % [shot.impacts[0], near,
			_game.combat.trace.line_of_sight(shot.impacts[0], near), _game.player_for(VICTIM).health.is_protected(_game.current_tick())])
		for d in shot.damages:
			print("      %s" % d.describe()))


## A clear line onto prop [param id] from two and a half metres off: [from, direction], or empty.
func _line_to(field: GSPropPhysField, id: int) -> Array:
	var body := field.bodies()[id]
	var box := AABB()
	for shape: CollisionShape3D in body.find_children("*", "CollisionShape3D", true, false):
		var one: AABB = shape.global_transform * shape.shape.get_debug_mesh().get_aabb()
		box = one if box.size == Vector3.ZERO else box.merge(one)
	for i in 16:
		var d := Vector3.FORWARD.rotated(Vector3.UP, TAU * i / 16.0)
		var hit := _game.combat.trace.ray(box.get_center() - d * 2.5, d, 3.0, [])
		if hit.ok() and hit.collider == body:
			return [box.get_center() - d * 2.5, d]
	return []


func _shoot(line: Array, damage: float) -> void:
	var shot := GSShot.make(&"rifle", SHOOTER, _game.current_tick(), 0)
	shot.origin = line[0]
	shot.direction = line[1]
	shot.pellets = [line[1]]
	shot.damage = damage
	shot.max_range = 30.0
	_game.combat.set_authoritative_origin(SHOOTER, line[0])
	_game.call(&"_resolve_shot", shot, -1.0)

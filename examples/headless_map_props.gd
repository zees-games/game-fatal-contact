extends "lossy_base.gd"

const EXPECTED_CHECKS := 49
const EXPECTED_SECTIONS := 9
const MAP := &"dm-morpheus"
const SHOOTER := 9101
const VICTIM := 9102
const FcPropHulls := preload("../maps/fc_prop_hulls.gd")
const PropPhys := preload("res://addons/gs_game/core/gs_game_map_phys.gd")

## A converted map's crates and barrels over a real server and real ENet clients: both ends build the same shapes, no hull
## stays where a prop stood, a shot barrel goes off through the game's own explosion with the shooter's credit, sets off its
## neighbours, a joiner sees them gone and a new round brings them back. The map editor's changes reach both ends whichever
## builds first, and the weather and a tornado move them. Without the map linked it says so and passes.

var _booms: Array[Array] = []
## Checks left out because an optional addon is not in this build.
var _skipped := 0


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
	_map_layers = true
	Engine.physics_ticks_per_second = TICK_RATE
	if await _boot():
		var a := await _join("A")
		if _check(a.get("bridge") != null, "a client connects over ENet", str(a.get("error", ""))):
			await _body(a)
	await _teardown()
	GSPaths.remove_tree(DATA)
	_report_sections(_entered, _completed, EXPECTED_SECTIONS, EXPECTED_CHECKS - _skipped)


func _join(label: String) -> Dictionary:
	var made := await _connect_client(label, _server.config.effective_enet_port())
	_clients[label] = made
	if made.get("game") != null:
		var game: FcGame = made["game"]
		var _c := game.map_props_built.connect(_lift.bind(game))
	if not get_tree().physics_frame.is_connected(_answer):
		var _a := get_tree().physics_frame.connect(_answer)
	return made


## A real client answers every tick; these send no input, and the server holds the events of a client that says nothing.
func _answer() -> void:
	if _module() == null:
		return
	var bridge: Object = _module().bridge
	for peer: int in bridge._ready_peers:
		bridge._heard(peer)


func _leave(label: String) -> void:
	var gone: Dictionary = _clients[label]
	(gone["link"] as GSClientLink).disconnect_from_server("test over")
	await get_tree().process_frame
	(gone["side"] as Node).queue_free()
	var _was := _clients.erase(label)
	await get_tree().process_frame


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


## One process stands in for several machines: a client's map and props stand in the server's World3D and tree, so they are
## taken off every layer, and out of the reach of the server's disasters.
func _lift(game: FcGame) -> void:
	game.map.collision_root.collision_layer = 0
	if game.map_props == null:
		return
	for body: RigidBody3D in game.map_props.field.bodies():
		_lift_body(body)
		body.set_meta(&"disaster_immune", true)
		# A prop that comes back in a new round is solid again. Deferred is still ahead of the physics step.
		var _on := body.visibility_changed.connect(_lift_body.bind(body), CONNECT_DEFERRED)


static func _lift_body(body: RigidBody3D) -> void:
	body.collision_layer = 0
	body.collision_mask = 0


func _follow(record: Dictionary) -> GSPropPhysField:
	var game: FcGame = record["game"]
	var _moved := game.change_map(FcMap.by_id(MAP))
	_lift(game)
	return _field_of(game)


static func _field_of(game: FcGame) -> GSPropPhysField:
	return game.map_props.field if game.map_props != null else null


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
	_wind(0.0)  # A round rolls its own weather, and a storm moves what the checks below stand by.
	_check(_game.change_map(FcMap.by_id(MAP)).ok, "the server moves to %s" % MAP)
	# The module does this when its map changer changes the map; the game was told directly here.
	FcMapLayer.open(_module().net, String(MAP))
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

	_section("a new round")
	_game.map_props.reset()
	_check(_gone(field).is_empty(), "every prop is back on the server")
	_check(await _until(func() -> bool: return _gone(copy).is_empty(), RELIABLE_SECONDS), "and on the client", str(_gone(copy)))
	await _wait_game(1.0)
	_check(_gone(field).is_empty(), "and stays there", str(_gone(field)))
	_done()

	# One client from here: an edit is told to every layer in the process, and a second client's would answer for the first's.
	await _leave("B")
	await _edited(_clients["A"])
	await _blown(_clients["A"])

	_section("another map")
	_check(_game.change_map(FcMap.dm_box()).ok and _game.map_props == null, "a map without props has none")
	await _wait_game(0.5)
	_done()


# --- The map editor ---


static func _edit(index: int, model: String, at: Array, phys: Variant, row := {}) -> Dictionary:
	return {"op": "set", "kind": "map_props", "id": PropPhys.item_id(index),
		"item": {"model": model, "at": at, "index": index, "phys": phys, "row": row}}


## Whether both ends have the same props now, shape for shape, and nothing broken on either.
func _alike(client: FcGame) -> bool:
	var here := _field_of(_game)
	var there := _field_of(client)
	if here == null or there == null or here.bodies().size() != there.bodies().size():
		return false
	for i in here.bodies().size():
		if _shapes(here.bodies()[i]) != _shapes(there.bodies()[i]):
			return false
	return _gone(here) == _gone(there)


## What [method _alike] compares, for a failed check's line.
func _both(client: FcGame) -> String:
	var here := _field_of(_game)
	var there := _field_of(client)
	if here == null or there == null:
		return "no props on %s" % ("the server" if here == null else "the client")
	var differ: Array[int] = []
	for i in mini(here.bodies().size(), there.bodies().size()):
		if _shapes(here.bodies()[i]) != _shapes(there.bodies()[i]):
			differ.append(i)
	return "%d and %d, broken %s and %s, other shapes %s" % [here.bodies().size(), there.bodies().size(), _gone(here), _gone(there), differ]


## Whether the client's copy of prop [param id] goes where the server's is pushed: only when it took the state of this build.
## A client that built an edit before the server told it builds once more when it is told: wait that out.
func _settled(client: FcGame) -> void:
	var field := 0
	var still := 0
	var until := Time.get_ticks_msec() + int(RELIABLE_SECONDS * 1000.0)
	while still < 90 and Time.get_ticks_msec() < until:
		var now := _field_of(client).get_instance_id()
		still = still + 1 if now == field else 0
		field = now
		await get_tree().physics_frame


func _follows(client: FcGame, id: int) -> bool:
	await _settled(client)
	var body: RigidBody3D = _field_of(_game).bodies()[id]
	var was := body.global_position
	var there: Node3D = _field_of(client).bodies()[id]
	var there_was := there.global_position
	body.apply_central_impulse(Vector3.UP * body.mass * 4.0)
	var peak := Vector2.ZERO
	var until := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < until and is_instance_valid(body) and is_instance_valid(there):
		peak = Vector2(maxf(peak.x, body.global_position.y - was.y), maxf(peak.y, there.global_position.y - there_was.y))
		await get_tree().physics_frame
	if not is_instance_valid(body) or not is_instance_valid(there):
		print("    built again while prop %d moved" % id)
		return false
	print("    prop %d rose %.3f m, the copy %.3f m, then %.3f m apart, asleep %s" % [id, peak.x, peak.y, there.global_position.distance_to(body.global_position), body.sleeping])
	return peak.x > 0.1 and peak.y > peak.x * 0.5 and there.global_position.distance_to(body.global_position) < 0.1


func _edited(a: Dictionary) -> void:
	_section("the map editor changes them")
	var client: FcGame = a["game"]
	var layers := GSGameMapLayers.of(_module().net)
	var copy := GSGameMapLayers.of(a["net"])
	if not _check(layers != null and layers.layer.map_id == String(MAP) and copy != null, "the server has the map's layer open"):
		return
	layers.save_delay = -1.0
	var solid: Node3D = _game.map.collision_root
	var base: Array = solid.get_meta(FcPropHulls.BASE)
	var count := base.size()
	var before := JSON.stringify(base)
	_check(await _until(func() -> bool: return copy.layer.map_id == String(MAP), RELIABLE_SECONDS), "and the client is sent it")

	var barrel: Dictionary = base[1]
	var hull: CollisionShape3D = (solid.get_meta(FcPropHulls.SHAPES) as Array)[int(barrel["drop"][0])]
	var still := _edit(int(barrel["prop"]), barrel["model"], barrel["at"], false)
	_check(hull.disabled and layers.layer.apply_ops([still]).ok, "a barrel is made static")
	_check(await _until(func() -> bool: return _field_of(client).bodies().size() == count - 1 and _alike(client), RELIABLE_SECONDS),
		"both ends have one fewer", _both(client))
	_check(not hull.disabled, "and its hull is solid again")
	_check(await _follows(client, 0), "the client follows the server's new build")

	# The client's machine builds first: its layer has the edits before the server's own.
	var found := _loose_hull(solid)
	var box: Array = found["box"]
	var loose := _edit(9000, "models/test/loose.mdl", [box[0], box[1], box[2]], PropPhys.edited(null, "phys_on", true),
		{"yaw": 0.0, "box": {"centre": [box[0], box[1], box[2]], "size": [box[3], box[4], box[5]], "yaw": 0.0}})
	_check(copy.layer.apply_ops([loose]).ok, "a static prop is made loose, on the client's end first")
	var _built := await _until(func() -> bool: return _field_of(client).bodies().size() == count, 5.0)
	_check(_field_of(client).bodies().size() == count and _field_of(_game).bodies().size() == count - 1, "which builds it alone", _both(client))
	_check(layers.layer.apply_ops([loose]).ok and await _until(func() -> bool: return _field_of(_game).bodies().size() == count and _alike(client), RELIABLE_SECONDS),
		"the server builds the same", _both(client))
	_check((found["shape"] as CollisionShape3D).disabled, "its hull is no longer the map's")
	_check(await _follows(client, 0), "and the client follows that build too")

	await _placed(client, layers, solid, count)

	_check(layers.layer.apply_ops([{"op": "unset", "kind": "map_props", "id": still["id"]},
		{"op": "unset", "kind": "map_props", "id": loose["id"]}]).ok, "the edits are taken back")
	_check(await _until(func() -> bool: return _field_of(client).bodies().size() == count and _alike(client), RELIABLE_SECONDS) \
		and hull.disabled and not (found["shape"] as CollisionShape3D).disabled, "and the map has its own props again")
	_check(JSON.stringify(base) == before, "the map's document was never written to")
	_done()


## A prop somebody puts on the map, with physics: a body on both ends that the layer's drawn prop follows.
func _placed(client: FcGame, layers: GSGameMapLayers, solid: Node3D, count: int) -> void:
	var at: Vector3 = _field_of(_game).bodies()[0].global_position + Vector3.UP * 1.5
	var id := str(layers.layer.add_prop("crate", at).value)
	var item: Dictionary = layers.layer.table("props")[id].duplicate(true)
	item["phys"] = PropPhys.edited(null, "phys_on", true)
	var set_it := layers.layer.apply_ops([{"op": "set", "kind": "props", "id": id, "item": item}])
	_check(set_it.ok and await _until(func() -> bool: return _field_of(client).bodies().size() == count + 1 and _alike(client), RELIABLE_SECONDS),
		"a placed crate is one more on both ends", _both(client))
	var rows := FcPropHulls.rows_on(solid)
	_check(str((rows[-1] as Dictionary).get("layer")) == id, "in a row the level does not draw")
	var _gone_now := layers.layer.apply_ops([{"op": "unset", "kind": "props", "id": id}])


## A hull of the map about a crate's size that no prop has: {shape, box}.
static func _loose_hull(solid: Node3D) -> Dictionary:
	var boxes: Array = FcPropHulls._solid_boxes(solid)
	var shapes: Array = solid.get_meta(FcPropHulls.SHAPES)
	for i in boxes.size():
		var box: Array = boxes[i]
		if box.size() == 7 and not (shapes[i] as CollisionShape3D).disabled and minf(minf(box[3], box[4]), box[5]) > 0.4 \
				and maxf(maxf(box[3], box[4]), box[5]) < 1.5:
			return {"shape": shapes[i], "box": box}
	return {}


# --- The weather ---


func _blown(a: Dictionary) -> void:
	_section("the wind and a disaster")
	var air: Node = _game.air
	if air == null or not air.need_disasters():
		print("SKIP: this build has no gs_weather or no natural_disasters")
		_skipped = 4
		_done()
		return
	var field := _field_of(_game)
	air.wind_speed = 20.0
	air.reroll()
	await _wait_game(0.5)
	_check(field.wind.length() > 1.0 and field.wind.distance_to(air.wind) < 3.0, "the match's wind is the props'", str(field.wind))
	air.wind_speed = 0.0
	air.reroll()
	var body: RigidBody3D = field.bodies()[0]
	var was := body.global_position
	var begun: GSResult = air.disasters.manager.start(&"tornado", {"origin": was, "radius": 25.0, "intensity": 2.0, "duration": 8.0})
	var top := [0.0]
	var _saw := await _until(func() -> bool:
		top[0] = maxf(top[0], body.global_position.distance_to(was))
		return top[0] > 1.0, 9.0)
	_check(begun.ok and top[0] > 1.0, "a tornado throws a prop", "%.2f m" % top[0])
	air.disasters.manager.stop()
	var there: Node3D = _field_of(a["game"]).bodies()[0]
	await _until(func() -> bool: return body.linear_velocity.length() < 0.05 and there.global_position.distance_to(body.global_position) < 0.1, 12.0)
	_check(there.global_position.distance_to(body.global_position) < 0.1, "and the client sees it where it lands",
		"%.3f m apart" % there.global_position.distance_to(body.global_position))
	_wind(26.0)
	var again := _game.change_map(FcMap.by_id(MAP)).ok
	var fastest := 0.0
	for _i in 12:
		await get_tree().physics_frame
		for prop: RigidBody3D in _field_of(_game).bodies():
			fastest = maxf(fastest, prop.linear_velocity.length())
	_check(again and fastest < 26.0, "a map that loads in a storm throws no prop", "%.1f m/s" % fastest)
	_wind(0.0)
	_done()


func _wind(speed: float) -> void:
	if _game.air != null:
		_game.air.wind_speed = speed
		_game.air.reroll()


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

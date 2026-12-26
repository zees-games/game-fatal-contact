extends Node
## Vehicles in Fatal Contact (`fc_vehicles 1`): the game side of gs-vehicle. It exists only while the
## cvar is on; with it off `FcGame.vehicles` is null, nothing below is loaded and a tick costs one null
## check. Server authoritative: on the server (or an offline match) it spawns from the map's pads,
## turns seated players' commands into vehicle commands, fires the mounts and applies damage. On a
## client the same node is a mirror that [code]fc_net_vehicles.gd[/code] fills.
##
## gs_vehicle and fc_vehicles are linked addons, so their scripts are loaded at run time and held
## untyped: the game parses and runs without them.

const Input_ := preload("fc_vehicle_input.gd")
const FcContent := preload("fc_content.gd")
const FcPaths := preload("fc_paths.gd")
const FcMapLayer := preload("fc_map_layer.gd")
const People := preload("fc_vehicle_people.gd")
const AirSpace := preload("fc_air_space.gd")

const ROOT := "res://addons/gs_vehicle/"
## Metres from a vehicle's hull within which `use` boards it, and from its centre with a gs-vehicle
## that does not measure hulls.
const ENTER_REACH := 2.5
const ENTER_RANGE := 4.0
## Speed a small-arms round does to a vehicle, as a share of its damage, unless the def says.
const BULLET_SCALE := 0.5
const TANK_BULLET_SCALE := 0.1

## The FcGame, untyped so this file does not preload the game that preloads it.
var game = null
var spawner: Node = null
var pads: Node = null
var crew: RefCounted = null
var catalogue: Object = null
## Instance id -> gs_vehicle_mounts, when the addon has mounts.
var mounts: Dictionary = {}
## Player id -> {vehicle: instance id, yaw, pitch} for everybody this node holds in a seat.
var seated: Dictionary = {}
## A client's copies of the server's vehicles, instance id -> instance.
var mirrors: Dictionary = {}
## [player id, action] presses waiting for the tick: 0 is `use`, 1 the next seat.
var asks: Array = []
## Run-over damage and the bots on their way to a vehicle; the server's only.
var people: RefCounted = null
## Where the vehicle last put somebody out: the ride's own swept point.
var _put_out: Variant = null
## Instance id -> [attacker, weapon id] of the last damage, for the kill feed.
var _last_hit: Dictionary = {}
## The level's static bodies, on a server whose built-in map is otherwise only boxes in a list.
var _ground: Node3D = null
## Lets aircraft out of an imported map's sky box.
var _air: Node = null
var _down := PhysicsRayQueryParameters3D.new()
## gs-sim's twins of _shoot_vehicles' casts and _enemy_of's scan; null where the library has none.
var _shots: Object = null
var _crowd: Object = null
var _natives_probed := false
## How far past its box a hull can still be struck (a turned barrel).
const HULL_MARGIN := 3.0
## Whether an aircraft is out of the sky box now, so shots pass its walls.
var sky_open := false


func _ready() -> void:
	game.toys_clearing.connect(clear)
	game.toys_built.connect(build)
	if game.map != null:
		build()


func shutdown() -> void:
	clear()
	if game.toys_clearing.is_connected(clear):
		game.toys_clearing.disconnect(clear)
		game.toys_built.disconnect(build)


func clear() -> void:
	for id: int in seated.keys():
		_unseat(id)
	seated.clear()
	for id: int in mounts.keys():
		if not mirrors.has(id):
			mounts.erase(id)
	asks.clear()
	people = null
	_last_hit.clear()
	if game.projectiles != null and game.projectiles.detonated.is_connected(_on_detonated):
		game.projectiles.detonated.disconnect(_on_detonated)
	_open_shots(false)
	for node: Node in [pads, spawner, _ground, _air]:
		if node != null and is_instance_valid(node):
			remove_child(node)
			node.queue_free()
	pads = null
	spawner = null
	_ground = null
	_air = null


## The catalogue, the spawner and the map's pads. A mirror needs only the catalogue.
func build() -> void:
	clear()
	if game.map == null or not ResourceLoader.exists(ROOT + "runtime/gs_vehicle_spawner.gd"):
		return
	var providers := ROOT + "core/gs_vehicle_providers.gd"
	if not ResourceLoader.exists(providers):
		GSLog.warn("vehicle", "gs_vehicle has no providers script; no vehicles", {})
		return
	catalogue = load(providers).catalogue()
	if not game.is_authority:
		return
	_add_ground()
	spawner = load(ROOT + "runtime/gs_vehicle_spawner.gd").new()
	spawner.name = "Spawner"
	spawner.catalogue = catalogue
	spawner.authoritative = true
	spawner.world_budget = 0
	spawner.per_player_budget = 0
	spawner.spawn_interval = 0.0
	add_child(spawner)
	spawner.ride.carry_rider_nodes = false
	spawner.spawned.connect(_on_spawned)
	spawner.destroyed.connect(_on_destroyed)
	spawner.removed.connect(_on_removed)
	spawner.ride.exited.connect(func(_v: Object, _rider: StringName, _seat: Object, at: Vector3) -> void: _put_out = at)
	crew = _make_crew()
	people = People.new(self)
	_add_pads()
	if game.projectiles != null:
		game.projectiles.detonated.connect(_on_detonated)


## Something for the wheels to stand on. A machine that draws the level has its bodies, an imported
## map's solid is the game's, and prop modes add their own; a second set would double every contact.
func _add_ground() -> void:
	if not game.headless or game.map.is_imported():
		return
	for props: Node in get_tree().get_nodes_in_group(&"arena_props"):
		if game.is_ancestor_of(props):
			return
	_ground = game.map.to_collision()
	_ground.name = "Ground"
	add_child(_ground)
	if game.player_stack != null:
		game.player_stack.classify_tree(_ground, &"world")


func _add_pads() -> void:
	var path := ROOT + "runtime/gs_vehicle_pads.gd"
	if not ResourceLoader.exists(path):
		GSLog.warn("vehicle", "gs_vehicle has no pads script; no vehicles spawn", {})
		return
	var script: GDScript = load(path)
	pads = script.new()
	pads.name = "Pads"
	pads.spawner = spawner
	pads.team_of = func(rider: StringName) -> String:
		var team: int = game.team_of(String(rider).to_int())
		return str(team) if team > 0 else ""
	# A free-for-all has no sides: a map's team pads are anyone's there.
	pads.set(&"teams_on", func() -> bool: return not game.teams().is_empty())
	# For a pad's player range, and for what a random pad may put on water.
	pads.set(&"players_fn", player_count)
	pads.set(&"water_fn", _on_water)
	add_child(pads)
	read_pads()
	pads.set_enabled(true)


## The players a vehicle pad's range is about.
# hot-script: asked by a pad with a player range, twice a second, never per tick
func player_count() -> int:
	if game.vehicle_count_bots:
		return game.players().size()
	var people_in := 0
	for player in game.players():
		if not is_bot(player.player_id):
			people_in += 1
	return people_in


## A pad under or just above the map's water is a water pad.
# hot-script: when a random pad is put in force, never per tick
func _on_water(pos: Vector3) -> bool:
	var surface := water_surface(pos.x, pos.z)
	return not is_nan(surface) and pos.y <= surface + 1.5


## Puts the map's pads in force: the edited ones its layer holds, else the ones saved with its world.
func read_pads() -> void:
	if pads == null:
		return
	var edited: Variant = FcMapLayer.pads(String(game.map.id)) if game.map != null else null
	if edited is Array:
		pads.apply(edited)
		return
	var world := str(load(FcPaths.rebase("res://game/fc_map_edit.gd")).pads_doc(game))
	pads.apply(pads.get_script().read_world(world) if not world.is_empty() else [])


func _make_crew() -> RefCounted:
	var path := ROOT + "crew/gs_vehicle_crew.gd"
	if not ResourceLoader.exists(path):
		return null
	var made: RefCounted = load(path).new()
	made.is_person = func(rider: StringName) -> bool: return not is_bot(String(rider).to_int())
	made.target = _enemy_of
	made.goal = func(bot: Variant) -> Variant: return _enemy_of(bot, _player_of(bot).position if _player_of(bot) != null else Vector3.ZERO)
	made.flies = func(vehicle: Object) -> bool: return Input_.flies(vehicle)
	return made


func _player_of(bot: Variant) -> Variant:
	return game.player_for(String(bot).to_int() if bot is StringName or bot is String else int(bot))


## The nearest living enemy's chest, or null.
func _enemy_of(bot: Variant, from: Vector3) -> Variant:
	var me = _player_of(bot)
	if me == null:
		return null
	_probe_natives()
	if _crowd != null:
		var found: Variant = _crowd.nearest_enemy(game.players(), me, from, game.team_of)
		return null if found == null else found.position + Vector3.UP
	var team: int = game.team_of(me.player_id)
	var best: Variant = null
	var best_d := INF
	for other in game.players():
		if other == me or not other.is_alive() or (team > 0 and game.team_of(other.player_id) == team):
			continue
		var d := from.distance_squared_to(other.position)
		if d < best_d:
			best_d = d
			best = other.position + Vector3.UP
	return best


func all_vehicles() -> Array:
	return spawner.all_vehicles() if spawner != null else mirrors.values()


func _on_spawned(vehicle: Object) -> void:
	# A boat floats and drives only where the game says there is water: the map's own volumes.
	if vehicle.chassis != null and &"water_height" in vehicle.chassis:
		vehicle.chassis.water_height = water_surface
	if _flies(vehicle) and game.map != null:
		_air_space().open(game.map.collision_root, vehicle.body())
	var path := ROOT + "runtime/gs_vehicle_mounts.gd"
	if not ResourceLoader.exists(path):
		return
	var made: RefCounted = load(path).new()
	made.setup(vehicle)
	mounts[vehicle.instance_id] = made


## The map's water surface over (x, z), or NAN where the map has none.
func water_surface(x: float, z: float) -> float:
	var best := NAN
	if game.map == null or game.map.mechanics == null:
		return best
	for box: AABB in game.map.mechanics.water:
		if x >= box.position.x and x <= box.end.x and z >= box.position.z and z <= box.end.z \
				and not box.end.y <= best:
			best = box.end.y
	return best


func _on_removed(vehicle: Object, _reason: StringName) -> void:
	mounts.erase(vehicle.instance_id)
	_last_hit.erase(vehicle.instance_id)
	if crew != null:
		crew.forget(vehicle.instance_id)


## A wreck takes its crew with it.
func _on_destroyed(vehicle: Object, by: StringName) -> void:
	var hit: Array = _last_hit.get(vehicle.instance_id, [String(by).to_int(), vehicle.def.id])
	for id: int in seated.keys():
		if seated[id].vehicle != vehicle.instance_id:
			continue
		_unseat(id)
		var player = game.player_for(id)
		if player == null or not player.is_alive():
			continue
		var damage := GSDamage.make(int(hit[0]), id, 10000.0, game.combat.damage_type(FcContent.DAMAGE_WORLD))
		damage.weapon_id = hit[1]
		damage.tick = game.current_tick()
		game.combat.apply_damage(damage)


func vehicle_of_player(id: int) -> Object:
	var held: Dictionary = seated.get(id, {})
	return find(held.vehicle) if not held.is_empty() else null


func find(instance: int) -> Object:
	return spawner.get_vehicle(instance) if spawner != null else mirrors.get(instance)


static func closed_of(def: Object) -> bool:
	return bool(def.meta.get("enclosed", def.id == &"tank" or def.id == &"jet"))


## A key press, from this machine or a client's: it waits for the tick.
func ask(player_id: int, action: int) -> void:
	# One a player, so nobody's flood crowds out the others.
	for one: Array in asks:
		if one[0] == player_id:
			return
	asks.append([player_id, action])


func _answer_asks() -> void:
	# A held player neither gets in nor out: the hold and a closed seat both keep `invulnerable`.
	if game.round_frozen():
		asks.clear()
		return
	for one: Array in asks:
		var player = game.player_for(one[0])
		if player == null or not player.is_alive():
			continue
		if one[1] == 0:
			toggle(player)
		elif one[1] == 2:
			honk(player)
		else:
			next_seat(player)
	asks.clear()


## The `use` key: out of the seat, or into the nearest vehicle in reach.
func toggle(player: Object) -> void:
	if spawner == null or not player.is_alive():
		return
	var id: int = player.player_id
	var vehicle = vehicle_of_player(id)
	if vehicle != null:
		if spawner.ride.exit(vehicle, StringName(str(id))).ok:
			_unseat(id, _put_out)
		return
	var near: Object = null
	var best := INF
	for other in all_vehicles():
		if not other.is_alive() or other.is_full() or not in_reach(player, other):
			continue
		var d := hull_distance(other, player.position)
		if d < best:
			best = d
			near = other
	if near != null:
		board(player, near, &"")


func in_reach(player: Object, vehicle: Object) -> bool:
	return hull_distance(vehicle, player.position) <= (ENTER_REACH if vehicle.has_method(&"distance_to") else ENTER_RANGE)


static func hull_distance(vehicle: Object, at: Vector3) -> float:
	return vehicle.distance_to(at) if vehicle.has_method(&"distance_to") else at.distance_to(vehicle.position())


## The driver's horn: a count the clients hear go up.
func honk(player: Object) -> void:
	var vehicle = vehicle_of_player(player.player_id)
	if vehicle == null:
		return
	var seat_id: StringName = vehicle.seat_of(StringName(str(player.player_id)))
	for seat in vehicle.def.seats:
		if seat.id == seat_id and seat.drives:
			vehicle.meta["horn"] = (int(vehicle.meta.get("horn", 0)) + 1) & 255


## The next free seat of the vehicle the player is in.
func next_seat(player: Object) -> void:
	var vehicle = vehicle_of_player(player.player_id)
	if vehicle == null:
		return
	var rider := StringName(str(player.player_id))
	var seats: Array = vehicle.def.seats
	var at := 0
	for i in seats.size():
		if seats[i].id == vehicle.seat_of(rider):
			at = i
	for step in range(1, seats.size()):
		var seat_id: StringName = seats[(at + step) % seats.size()].id
		if vehicle.is_seat_taken(seat_id):
			continue
		spawner.ride.exit(vehicle, rider, true)
		_unseat(player.player_id)
		if not board(player, vehicle, seat_id):
			_place(player, _put_out)
		return


func board(player: Object, vehicle: Object, seat_id: StringName) -> bool:
	var id: int = player.player_id
	var rider := StringName(str(id))
	if pads != null and not str(pads.refusal(rider, vehicle)).is_empty():
		return false
	if not spawner.ride.enter(vehicle, rider, null, seat_id).ok:
		return false
	var taken: StringName = vehicle.seat_of(rider)
	var closed := closed_of(vehicle.def)
	seated[id] = {"vehicle": vehicle.instance_id, "seat": taken, "yaw": 0.0, "pitch": 0.0, "closed": closed,
		"invulnerable": player.health.invulnerable}
	for body in player.find_children("*", "CollisionObject3D", true, false):
		vehicle.node.add_collision_exception_with(body)
	if closed:
		player.health.invulnerable = true
	player.arsenal.disabled = true
	return true


## Gives the player their body back, at [param at] when the vehicle put them out.
func _unseat(id: int, at: Variant = null) -> void:
	var held: Dictionary = seated.get(id, {})
	if held.is_empty():
		return
	seated.erase(id)
	var player = game.player_for(id)
	if player == null:
		return
	# Put out during the round's hold (a wreck, a map change): the hold gives the player back, not this.
	if game._round_frozen_ids.has(id):
		game._round_frozen_ids[id] = held.invulnerable
	else:
		if held.closed:
			player.health.invulnerable = held.invulnerable
		player.arsenal.disabled = false
	var vehicle = spawner.get_vehicle(held.vehicle) if spawner != null else null
	if vehicle != null and vehicle.node != null:
		for body in player.find_children("*", "CollisionObject3D", true, false):
			vehicle.node.remove_collision_exception_with(body)
	if people != null:
		people.spare(id)
	if at is Vector3:
		_place(player, at)


static func _place(player: Object, at: Vector3) -> void:
	player.controller.teleport(at, player.controller.state.yaw, 0.0)
	player.position = at


## Before the players move: riders' commands become vehicle commands and are replaced by still ones,
## and bots that are boarding or riding are steered by the crew.
func before_players(commands: Dictionary) -> void:
	if spawner == null or not game.is_authority:
		return
	_answer_asks()
	for id: int in seated.keys():
		var player = game.player_for(id)
		var vehicle = vehicle_of_player(id)
		if player == null or not player.is_alive() or vehicle == null or vehicle.seat_of(StringName(str(id))) == &"":
			if vehicle != null:
				spawner.ride.exit(vehicle, StringName(str(id)), true)
			_unseat(id)
			continue
		if is_bot(id):
			Input_.crew(self, commands, id, vehicle)
		else:
			Input_.ride(self, commands, id, vehicle)
	people.walk_bots(commands)


## A server's bots have session ids from BOT_SESSION_BASE; a solo client's offline bots have
## small ones and are told apart by the meta the client gives them.
func is_bot(id: int) -> bool:
	if id >= game.BOT_SESSION_BASE:
		return true
	var player = game.player_for(id)
	return player != null and (player.has_meta(&"bot") or player.has_meta(&"offline_bot"))


## After the players moved: seats carry their riders, mounts turn, the guns' rounds that met a
## vehicle hurt it, and the vehicles take their tick.
func after_players(delta: float, shots: Array) -> void:
	if spawner == null or not game.is_authority:
		return
	for id: int in seated:
		var player = game.player_for(id)
		var vehicle = vehicle_of_player(id)
		if player == null or vehicle == null or vehicle.node == null:
			continue
		var at: Vector3 = Input_.seat_position(vehicle, seated[id].seat)
		# The hit zones are fitted from the feet: a sitter in an open seat has them under it, folded as a crouch,
		# so a shot at the drawn body lands.
		var seat = vehicle.def.get_seat(seated[id].seat)
		var sits: bool = seat != null and Input_.seat_pose(seat) != &"stand" and not closed_of(vehicle.def)
		if sits:
			var drop: float = player.figure.seat_height() if player.figure != null else 0.45
			at -= vehicle.node.global_basis.orthonormalized().y * drop
		player.controller.state.position = at
		player.controller.state.velocity = Vector3.ZERO
		player.position = at
		if sits:
			player.controller.state.crouch_fraction = 1.0
			player.fit_hitboxes_to_stance()
	for held: RefCounted in mounts.values():
		held.step(delta)
	if not shots.is_empty() and not all_vehicles().is_empty():
		_probe_natives()
		_load_hulls()
		for shot in shots:
			_shoot_vehicles(shot, false)
	people.run_over(delta)
	if _air != null and game.current_tick() % 4 == 0:
		watch_sky()
		if game.current_tick() % 16 == 0:
			_lose_the_strays()
	spawner.tick(delta)


func _flies(vehicle: Object) -> bool:
	# The def, not the chassis: a client's mirror has none.
	var script := String(vehicle.def.chassis_script_path)
	return script.ends_with("gs_vehicle_jet.gd") or script.ends_with("gs_vehicle_heli.gd")


func _air_space() -> Node:
	if _air == null:
		_air = AirSpace.new()
		_air.name = "AirSpace"
		add_child(_air)
	return _air


## Sky walls stay solid to shots and ground rays until an aircraft is out of the box; server and mirror alike.
func watch_sky() -> void:
	if _air == null:
		return
	var open := false
	for vehicle: Object in all_vehicles():
		if not _flies(vehicle) or vehicle.node == null:
			continue
		var out: bool = _air.outside(vehicle.position())
		open = open or out
		# Over the ceiling the ground rays must not stand the craft on it.
		if vehicle.chassis != null and &"ground_mask" in vehicle.chassis:
			vehicle.chassis.ground_mask = AirSpace.LAYER if out else 1
	if open != sky_open:
		_open_shots(open)


func _open_shots(open: bool) -> void:
	sky_open = open
	if _air != null and game.combat != null:
		_air.shots_pass(game.combat.trace, open)


## Metres of air under [param vehicle]'s hull: to the ground or a roof, never the sky box. The world height where
## there is nothing below.
# hot-script: one ray a frame for the one vehicle the local player flies
func height_above(vehicle: Object) -> float:
	var at: Vector3 = vehicle.node.global_position
	var without: Array[RID] = [vehicle.body().get_rid()]
	_down.from = at
	_down.to = at + Vector3.DOWN * 4000.0
	_down.collision_mask = 1
	if _air != null and _air.world_rid().is_valid():
		# Over the box, the world's ceiling is under the craft: its copy without the sky is not.
		without.append(_air.world_rid())
		_down.collision_mask = 1 | AirSpace.LAYER
	_down.exclude = without
	var space: PhysicsDirectSpaceState3D = vehicle.node.get_world_3d().direct_space_state
	var hit := space.intersect_ray(_down)
	if hit.is_empty():
		return at.y
	var hull: AABB = vehicle.hull()
	return maxf(at.y - float(hit.position.y) + hull.position.y, 0.0)


## [param shot_fx]'s drawn shots pass the sky walls while shots do.
func draws_pass(shot_fx: Object) -> void:
	if _air != null:
		_air.draws_pass(shot_fx, sky_open)


## Whether [param vehicle] is flying far enough out to be told to turn back. A client learns the box here.
func leaving(vehicle: Object) -> bool:
	if game.map == null or vehicle.node == null or not _flies(vehicle) or not _air_space().prepare(game.map.collision_root):
		return false
	return _air.warns(vehicle.node.global_position)


## Past the sky box there is no ground: a jet that leaves the combat area is wrecked, and so is a player falling under the map.
func _lose_the_strays() -> void:
	for vehicle: Object in spawner.all_vehicles():
		if _flies(vehicle) and _air.lost(vehicle.position()):
			spawner.damage(vehicle.instance_id, 100000.0, &"0")
	for player in game.players():
		if player.is_alive() and not seated.has(player.player_id) and _air.lost(player.position):
			var damage := GSDamage.make(0, player.player_id, 10000.0, game.combat.damage_type(FcContent.DAMAGE_WORLD))
			damage.tick = game.current_tick()
			game.combat.apply_damage(damage)


func _probe_natives() -> void:
	if not _natives_probed:
		_natives_probed = true
		Input_.probe_rider()
		_shots = Input_.native(&"GSSimVehicleShots")
		_crowd = Input_.native(&"GSSimVehicleCrowd")


## Where every hull is and how far it reaches, for the casts: a pellet near none of them is not cast.
func _load_hulls() -> void:
	if _shots == null:
		return
	var at := PackedVector3Array()
	var reach := PackedFloat64Array()
	for vehicle in all_vehicles():
		if vehicle.node == null:
			continue
		var box: AABB = vehicle.hull()
		at.append(vehicle.node.global_position)
		reach.append(box.get_center().length() + box.size.length() * 0.5 + HULL_MARGIN)
	_shots.hulls(at, reach)


## [param fresh] reads the hulls again: the tick's own shots share one reading.
func _shoot_vehicles(shot: GSShot, fresh := true) -> void:
	var space: PhysicsDirectSpaceState3D = game.get_viewport().find_world_3d().direct_space_state
	_probe_natives()
	# A library without through() cannot leave the sky walls out: the script casts then.
	if _shots != null and (not sky_open or _shots.has_method(&"through")):
		if _shots.has_method(&"through"):
			_shots.through(_air.world_rid() if sky_open else RID())
		if fresh:
			_load_hulls()
		var directions: Array = shot.pellets if not shot.pellets.is_empty() else [shot.direction]
		var from := 0
		while true:
			var found: Array = _shots.next(space, shot.origin, directions, shot.max_range, from)
			if found.is_empty():
				return
			_struck(shot, found[1])
			from = int(found[0]) + 1
	for direction: Vector3 in (shot.pellets if not shot.pellets.is_empty() else [shot.direction]):
		var query := PhysicsRayQueryParameters3D.create(shot.origin, shot.origin + direction * shot.max_range)
		if sky_open:
			query.exclude = [_air.world_rid()]
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue
		_struck(shot, hit.collider)


func _struck(shot: GSShot, collider: Object) -> void:
	var vehicle = spawner.vehicle_for_node(collider)
	if vehicle == null or seated.get(shot.attacker, {}).get("vehicle", 0) == vehicle.instance_id:
		return
	var scale := float(vehicle.def.meta.get("bullet_scale", TANK_BULLET_SCALE if vehicle.def.id == &"tank" else BULLET_SCALE))
	hurt(vehicle, shot.damage * scale, shot.attacker, shot.weapon_id)


func hurt(vehicle: Object, amount: float, attacker: int, weapon: StringName) -> void:
	if _is_friendly(vehicle, attacker):
		return
	_last_hit[vehicle.instance_id] = [attacker, weapon]
	spawner.damage(vehicle.instance_id, amount, StringName(str(attacker)))


## Whether the attacker's own side is aboard and the rules spare it. Their own vehicle they can hurt.
func _is_friendly(vehicle: Object, attacker: int) -> bool:
	var side: int = game.team_of(attacker)
	if side <= 0 or game.combat.rules.friendly_fire:
		return false
	for rider: StringName in vehicle.occupants.values():
		var id := String(rider).to_int()
		if id == attacker:
			return false
		if game.team_of(id) == side:
			return true
	return false


## A blast near a vehicle hurts it, falling off to nothing at the splash radius. A wall in between stops
## it, as it stops the splash on a player.
func _on_detonated(at: Vector3, spawn: GSWeaponSpawn) -> void:
	if spawner == null or spawn == null or spawn.splash_radius <= 0.0:
		return
	for vehicle in all_vehicles():
		var hull: bool = vehicle.has_method(&"distance_to")
		var reach: float = spawn.splash_radius if hull else spawn.splash_radius + 1.5
		var d := hull_distance(vehicle, at)
		if d < reach and _blast_reaches(at, vehicle):
			hurt(vehicle, maxf(spawn.splash_damage, spawn.damage) * (1.0 - d / reach), spawn.owner_entity, spawn.id)


## Whether a blast at [param at] can see the near side or the middle of [param vehicle], by the match's
## own trace. Vehicles' bodies do not hide each other (or themselves) from it, as players do not.
func _blast_reaches(at: Vector3, vehicle: Object) -> bool:
	if game.combat == null or game.combat.trace == null:
		return true
	var trace: GSTrace = game.combat.trace
	var kept := trace.exclude_rids
	var bodies: Array[RID] = kept.duplicate()
	for other: Object in all_vehicles():
		if other.body() != null:
			bodies.append(other.body().get_rid())
	trace.exclude_rids = bodies
	var centre: Vector3 = vehicle.position()
	var near := centre
	if vehicle.has_method(&"hull_centre"):
		centre = vehicle.hull_centre()
		var box: AABB = vehicle.hull()
		var frame: Transform3D = vehicle.node.global_transform
		near = frame * (frame.affine_inverse() * at).clamp(box.position, box.end)
	var reached := trace.line_of_sight(at, near) or trace.line_of_sight(at, centre)
	trace.exclude_rids = kept
	return reached

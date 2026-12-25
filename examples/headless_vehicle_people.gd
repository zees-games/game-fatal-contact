extends GSGameCheckSuite

## People around the vehicles: getting in and out, somebody run over, and a bot that walks to a vehicle round the
## walls instead of into them.
## Run: [code]godot --headless --path . res://examples/headless_vehicle_people.tscn[/code]

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcBots := preload("../game/fc_bots.gd")

const TICK_RATE := 64
const DRIVER := 1
const WALKER := 2
const BOT := FcGame.BOT_SESSION_BASE + 1

var game: FcGame = null
var veh: Node = null


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: people around the vehicles")
	game = FcGame.new()
	game.tick_rate = TICK_RATE
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	_check(game.setup(FcMap.dm_box()).ok, "sets up")
	_check(game.vehicles == null, "fc_vehicles 0 makes no vehicle node")
	var parsed := PackedStringArray()
	for script: String in ["vehicles", "vehicle_client", "vehicle_input", "vehicle_people", "vehicle_readout", "vehicle_net", "net_vehicles"]:
		if ResourceLoader.has_cached("res://game/fc_%s.gd" % script):
			parsed.append(script)
	_check(parsed.is_empty(), "and loads no vehicle script", ", ".join(parsed))
	game.vehicles_on = true
	game.bot_vehicle_drive = true
	game.bot_vehicle_ride = true
	game.sync_vehicles()
	veh = game.vehicles
	if _check(veh != null and veh.spawner != null and veh.people != null, "fc_vehicles 1 does"):
		game.start(0)
		game.add_player(DRIVER, "Driver")
		game.add_player(WALKER, "Walker")
		await _ticks(2)
		await _test_run_over_and_seats()
		await _test_bot_walk()
	game.queue_free()
	_report()
	get_tree().quit(0 if _failed == 0 else 1)


## One game tick in each physics frame, as a server runs them: the pads' timer and the space queries need the frame.
func _ticks(count: int, ids: Array = []) -> void:
	for i in count:
		await get_tree().physics_frame
		var commands := {}
		for id: int in ids:
			commands[id] = [GSFpsCommand.new(), GSWeaponCommand.new()]
		game.tick(commands)


func _humvee(at: Vector3) -> Object:
	veh.pads.apply([{"id": "one", "vehicle": "humvee", "pos": [at.x, at.y, at.z]}])
	await _ticks(TICK_RATE)
	for vehicle: Object in veh.all_vehicles():
		if vehicle.is_alive() and vehicle.def.id == &"humvee":
			return vehicle
	return null


func _put(id: int, at: Vector3) -> void:
	veh._place(game.player_for(id), at)
	game.end_spawn_protection(id)


func _test_run_over_and_seats() -> void:
	var car: Object = await _humvee(game.map.spawns[0].origin)
	if not _check(car != null, "a humvee spawns"):
		return
	_check(car.def.seats.size() == 5, "it has five seats")
	var height: float = car.position().y - game.map.spawns[0].origin.y
	_check(height > 0.75 and height < 1.25, "it stands on its wheels on a server's floor", "%.2f m up" % height)
	var driver := game.player_for(DRIVER)
	var walker := game.player_for(WALKER)
	_put(DRIVER, car.position() + car.node.global_basis.x * 40.0)
	veh.toggle(driver)
	_check(veh.vehicle_of_player(DRIVER) == null, "nobody boards from 40 m")
	_put(DRIVER, car.position() + car.node.global_basis.x * 2.5)
	if _check(game.round_frozen(), "the countdown holds everybody"):
		veh.ask(DRIVER, 0)
		await _ticks(1)
		_check(veh.vehicle_of_player(DRIVER) == null, "nobody boards while held: the hold's armour would stay on them")
	var held := 0
	while game.round_frozen() and held < TICK_RATE * 30:
		await _ticks(1)
		held += 1
	await _ticks(2)
	_put(DRIVER, car.position() + car.node.global_basis.x * 2.5)
	veh.ask(DRIVER, 0)
	veh.ask(DRIVER, 0)
	_check(veh.asks.size() == 1, "one press a player waits for the tick")
	await _ticks(1)
	if not _check(veh.vehicle_of_player(DRIVER) == car and String(car.driver()).to_int() == DRIVER, "use takes the wheel"):
		return
	var ahead: Vector3 = car.node.global_transform * Vector3(0.0, 0.0, car.hull().position.z - 0.2)
	_put(WALKER, ahead)
	var full := walker.health.health
	veh.people.run_over(1.0 / TICK_RATE)
	_check(walker.health.health == full, "a parked car hurts nobody")
	car.body().linear_velocity = -car.node.global_basis.z * 15.0
	var wheel := driver.health.health
	var killers: Array = []
	var note := func(damage: GSDamage) -> void: killers.append([damage.attacker, damage.victim, damage.weapon_id])
	game.combat.damage_applied.connect(note)
	veh.people.run_over(1.0 / TICK_RATE)
	game.combat.damage_applied.disconnect(note)
	_check(not walker.is_alive() or walker.health.health < full, "a car at 15 m/s hurts who it meets", "%s of %s" % [walker.health.health, full])
	_check(killers == [[DRIVER, WALKER, &"humvee"]], "the driver is credited, with the vehicle", str(killers))
	_check(driver.health.health == wheel, "and is not run over in the seat")
	car.body().linear_velocity = Vector3.ZERO
	veh.toggle(driver)
	_check(veh.vehicle_of_player(DRIVER) == null, "use gets out")
	_check(not driver.health.invulnerable, "and can be hurt again")
	_check(car.distance_to(driver.position) > 0.0 and car.distance_to(driver.position) < 4.0, "beside the car, not in it",
		str(car.distance_to(driver.position)))


## The two spawns in a bot's boarding range with the most corners between them.
func _test_bot_walk() -> void:
	var world: Object = FcBots.world_for(game)
	var from := Vector3.ZERO
	var to := Vector3.ZERO
	var corners := 0
	for a: Transform3D in game.map.spawns:
		for b: Transform3D in game.map.spawns:
			var far := a.origin.distance_to(b.origin)
			if far < 8.0 or far > 19.0:
				continue
			var points: PackedVector3Array = world.route_detail(a.origin, b.origin).points
			if points.size() > corners:
				corners = points.size()
				from = a.origin
				to = b.origin
	if not _check(corners > 0, "the map has a route to walk"):
		return
	print("  %d corners, %.1f m apart" % [corners, from.distance_to(to)])
	var aside := from
	for spawn: Transform3D in game.map.spawns:
		if minf(spawn.origin.distance_to(from), spawn.origin.distance_to(to)) > minf(aside.distance_to(from), aside.distance_to(to)):
			aside = spawn.origin
	_put(DRIVER, aside)
	var car: Object = await _humvee(to)
	if not _check(car != null, "a humvee spawns at the far end"):
		return
	# The other two stay: a match its players leave ends, and its end holds everybody still.
	_check(not game.round_frozen(), "the round is on")
	game.add_player(BOT, "Bot")
	_put(BOT, from)
	var took := 0
	while took < TICK_RATE * 14 and veh.vehicle_of_player(BOT) == null and game.player_for(BOT).is_alive():
		await _ticks(1, [BOT])
		took += 1
	_check(veh.vehicle_of_player(BOT) == car, "the bot walks there and gets in",
		"%d ticks, from %s to %s, at %s, the car at %s" % [took, from, to, game.player_for(BOT).position, car.position()])

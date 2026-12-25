extends GSGameCheckSuite

## Vehicles in a game: a boat gets the map's water, and every gun of a seat can be fired (the jet's second missile
## rack had no trigger), and a destroyed one is seen to explode.
## Run: [code]godot --headless --path . res://examples/headless_vehicles.tscn[/code]

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcVehicleClient := preload("../game/fc_vehicle_client.gd")

const TICK_RATE := 64


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: vehicles in a game")
	var game := FcGame.new()
	game.tick_rate = TICK_RATE
	game.headless = true
	game.is_authority = true
	game.register_service = false
	game.vehicles_on = true
	add_child(game)
	_check(game.setup(FcMap.dm_box()).ok, "sets up")
	game.sync_vehicles()
	var veh = game.vehicles
	if _check(veh != null and veh.spawner != null, "fc_vehicles 1 builds the vehicle node"):
		# The box arena has no volumes of its own.
		game.map.mechanics = FcMapMechanics.new()
		game.map.mechanics.water.append(AABB(Vector3(400.0, -4.0, 400.0), Vector3(100.0, 4.0, 100.0)))
		_check(veh.water_surface(450.0, 450.0) == 0.0 and is_nan(veh.water_surface(0.0, 0.0)), "the water surface is the map's volumes")
		game.start(0)
		var _a := game.add_player(1, "Pilot")
		veh.pads.apply([
			{"id": "boat", "vehicle": "gunboat", "pos": [450.0, 0.5, 450.0]},
			{"id": "jet", "vehicle": "jet", "pos": [-450.0, 50.0, -450.0]},
			{"id": "humvee", "vehicle": "humvee", "pos": [-450.0, 50.0, 450.0]},
		])
		# Pads refill from a timer, which a loop of ticks never lets run.
		veh.pads.step(1.0)
		for i in TICK_RATE:
			game.tick({})
		var boat: Object = null
		var jet: Object = null
		for v: Object in veh.all_vehicles():
			if v.def.id == &"gunboat":
				boat = v
			elif v.def.id == &"jet":
				jet = v
		if _check(boat != null and jet != null, "both pads spawn"):
			_check(boat.chassis.water_height.is_valid() and boat.chassis.water_height.call(450.0, 450.0) == 0.0, "the boat is told where the water is")
			var player := game.player_for(1)
			if _check(veh.board(player, jet, &"pilot"), "the pilot boards the jet"):
				var guns: Object = veh.mounts[jet.instance_id]
				var before := [guns.ammo(&"missile_left"), guns.ammo(&"missile_right"), guns.ammo(&"cannon")]
				var fire := GSWeaponCommand.new()
				fire.buttons = GSWeaponCommand.BUTTON_ALT
				for i in 8:
					game.tick({1: [GSFpsCommand.new(), fire]})
				var after := [guns.ammo(&"missile_left"), guns.ammo(&"missile_right"), guns.ammo(&"cannon")]
				_check(after[0] < before[0] and after[1] < before[1], "the alternate fires both missile racks", "%s -> %s" % [before, after])
				_check(after[2] == before[2], "and not the cannon")
				# Long enough for the racks to reload, then the key a player really presses: the right mouse button's aim.
				for i in TICK_RATE * 10:
					game.tick({})
				before = [guns.ammo(&"missile_left"), guns.ammo(&"missile_right")]
				fire.buttons = FcPlayer.BUTTON_AIM
				for i in 8:
					game.tick({1: [GSFpsCommand.new(), fire]})
				after = [guns.ammo(&"missile_left"), guns.ammo(&"missile_right")]
				_check(after[0] < before[0] or after[1] < before[1], "the right mouse button fires the missiles", "%s -> %s" % [before, after])
				var view: Node = FcVehicleClient.new()
				view.client = {"game": game}
				add_child(view)
				view.set_process(false)
				view.watch(veh)
				# The boat: the pilotless jet may have come down by now.
				_check(veh.spawner.destroy(boat.instance_id) and view.get_node_or_null("Explosion") != null, "a destroyed vehicle explodes where it stood")
				view.queue_free()
			_blast_and_walls(game, veh)
			_bot_boards(game, veh)
			_live_toggles(game, veh)
	game.queue_free()
	_report()
	get_tree().quit(0 if _failed == 0 else 1)


## A rocket behind a wall leaves the vehicle alone; the same rocket with nothing in the way does not.
func _blast_and_walls(game: FcGame, veh: Node) -> void:
	var humvee: Object = null
	for v: Object in veh.all_vehicles():
		if v.def.id == &"humvee":
			humvee = v
	var trace := game.combat.trace as GSTraceFlat
	if not _check(humvee != null and trace != null, "a humvee and the box arena's trace"):
		return
	var centre: Vector3 = humvee.hull_centre()
	var at := centre + Vector3(6.0, 0.5, 0.0)
	var spawn := GSWeaponSpawn.new()
	spawn.splash_radius = 8.0
	spawn.splash_damage = 100.0
	var kept := trace.boxes.size()
	var _t := trace.add_box(AABB(Vector3(centre.x + 4.5, centre.y - 20.0, centre.z - 20.0), Vector3(0.3, 40.0, 40.0)))
	trace.repack()
	var before: float = humvee.health
	veh._on_detonated(at, spawn)
	_check(humvee.health == before, "a wall stops a blast", "%s -> %s" % [before, humvee.health])
	var _b := trace.boxes.resize(kept)
	trace.box_materials.resize(kept)
	trace.repack()
	veh._on_detonated(at, spawn)
	_check(humvee.health < before, "and without the wall it hurts", "%s -> %s" % [before, humvee.health])


## The three cvars change a running game: a bot aboard gets out, and the vehicles go and come back.
## The bot is the one [method _bot_boards] put at the humvee's wheel.
func _live_toggles(game: FcGame, veh: Node) -> void:
	var humvee: Object = veh.vehicle_of_player(101)
	if not _check(humvee != null and humvee.driver() == &"101", "the bot is driving"):
		return
	game.bot_vehicle_drive = false
	for i in 8:
		game.tick({})
	_check(veh.vehicle_of_player(101) == null and humvee.driver() == &"", "drive off: the bot leaves the wheel")
	game.bot_vehicle_drive = true
	var player: FcPlayer = game.player_for(1)
	veh.toggle(player)
	player.controller.teleport(humvee.position() + Vector3(-3.0, 0.0, 0.0), 0.0, 0.0)
	player.position = player.controller.state.position
	if not _check(veh.board(player, humvee, &""), "a person takes the wheel"):
		return
	var bot: FcPlayer = game.player_for(101)
	game.bot_vehicle_ride = false
	_hold_beside(game, veh, bot, humvee)
	_check(veh.vehicle_of_player(101) == null, "ride off: a bot beside it stays out")
	game.bot_vehicle_ride = true
	_hold_beside(game, veh, bot, humvee)
	_check(veh.vehicle_of_player(101) == humvee, "ride on: the same bot boards the person's vehicle")
	game.bot_vehicle_ride = false
	for i in 8:
		game.tick({})
	_check(veh.vehicle_of_player(101) == null and veh.vehicle_of_player(1) == humvee, "ride off: the bot gets out, the person stays")
	game.vehicles_on = false
	game.sync_vehicles()
	_check(game.vehicles == null and player.arsenal.disabled == false, "fc_vehicles 0 frees them and hands the person back")
	for i in 8:
		game.tick({})
	game.vehicles_on = true
	game.sync_vehicles()
	_check(game.vehicles != null and game.vehicles.spawner != null, "fc_vehicles 1 builds them again")
	for i in 8:
		game.tick({})


## Long enough for a bot to be chosen (a bot that gave up rests) while it is kept in reach.
func _hold_beside(game: FcGame, veh: Node, bot: FcPlayer, vehicle: Object) -> void:
	for i in TICK_RATE * 6:
		if veh.vehicle_of_player(bot.player_id) != null:
			return
		bot.controller.teleport(vehicle.position() + Vector3(3.0, 0.0, 0.0), 0.0, 0.0)
		bot.position = bot.controller.state.position
		game.tick({})


## A solo client's bots have small ids, not the server's; they board all the same.
func _bot_boards(game: FcGame, veh: Node) -> void:
	var _b := game.add_player(101, "Bot")
	var bot: FcPlayer = game.player_for(101)
	bot.set_meta(&"offline_bot", true)
	var humvee: Object = null
	for v: Object in veh.all_vehicles():
		if v.def.id == &"humvee":
			humvee = v
	if not _check(humvee != null and bot != null, "a humvee and an offline bot"):
		return
	for i in 16:
		if veh.vehicle_of_player(101) != null:
			break
		bot.controller.teleport(humvee.position() + Vector3(3.0, 0.0, 0.0), 0.0, 0.0)
		bot.position = bot.controller.state.position
		game.tick({})
	_check(veh.vehicle_of_player(101) == humvee, "an offline bot beside a vehicle gets in")

extends GSGameCheckSuite

## Vehicles in a game: a boat gets the map's water, and every gun of a seat can be fired (the jet's second missile
## rack had no trigger), and a destroyed one is seen to explode.
## Run: [code]godot --headless --path . res://examples/headless_vehicles.tscn[/code]

const FcVehicles := preload("../game/fc_vehicles.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcSimHost := preload("../game/fc_sim_host.gd")
const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcVehicleClient := preload("../game/fc_vehicle_client.gd")
const FcVehicleNet := preload("../game/fc_vehicle_net.gd")
const FcNetVehicles := preload("../game/fc_net_vehicles.gd")
const FcMapEdit := preload("../game/fc_map_edit.gd")

const TICK_RATE := 64
const AirSpace := preload("../game/fc_air_space.gd")
const PlacePads := preload("../tools/place_pads.gd")


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: vehicles in a game")
	_pads_home()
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
				_test_wire(game, veh, jet)
				var view: Node = FcVehicleClient.new()
				view.client = {"game": game}
				add_child(view)
				view.set_process(false)
				veh.spawner.destroyed.connect(view._on_destroyed)
				# The boat: the pilotless jet may have come down by now.
				_check(veh.spawner.destroy(boat.instance_id) and view.get_node_or_null("Explosion") != null, "a destroyed vehicle explodes where it stood")
				view.queue_free()
			_blast_and_walls(game, veh)
			_bot_boards(game, veh)
			_live_toggles(game, veh)
			# The toggle frees and rebuilds the system, so the handling runs take the new one.
			await _handling(game, game.vehicles)
			await _start_menu_toggle(game)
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
	_edited_while_driven(veh, humvee)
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
	_scaled_pads(game, game.vehicles)


## A map editor takes away the pad of a vehicle somebody drives: clients keep seeing it.
func _edited_while_driven(veh: Node, humvee: Object) -> void:
	veh.pads.apply([])
	var rows: Array = FcNetVehicles.mirrored(veh.pads)
	if not _check(rows.size() == 1 and str(rows[0]["vehicle"]) == "humvee", "a driven vehicle whose pad is deleted is still sent", str(rows)):
		return
	var wire: GSNetBehaviour = FcVehicleNet.new()
	wire.vehicle = humvee
	wire.pads = veh.pads
	wire.pad_id = str(rows[0]["id"])
	wire.owner_node = veh
	wire.call(&"_register_net_vars")
	wire.pull()
	_check(wire.values[&"net_present"] and wire.values[&"net_position"] == humvee.node.global_position, "and its entity finds it")
	wire.free()


## Random pads with a player range: what each spot gets, and whether bots count.
func _scaled_pads(game: FcGame, veh: Node) -> void:
	var everyone := game.players().size()
	var rows := func(tag: String) -> Array:
		return [{"id": "%s_land" % tag, "vehicle": "random", "pos": [-450.0, 50.0, 0.0], "min_players": everyone},
			{"id": "%s_water" % tag, "vehicle": "random", "pos": [450.0, 0.5, 450.0], "min_players": everyone}]
	veh.pads.apply(rows.call("bots"))
	veh.pads.step(1.0)
	game.tick({})
	var got: Array = veh.all_vehicles().map(func(v: Object) -> String: return String(v.def.id))
	_check(got.size() == 2 and got.has("gunboat") and got.any(func(id: String) -> bool: return id in ["tank", "humvee", "motorcycle"]),
		"random pads fill with bots counted: a boat on the water, a land vehicle off it", str(got))
	_wreck_or_taken_back(game, veh)
	_unknown_definition(veh)
	game.vehicle_count_bots = false
	_check(veh.player_count() < everyone, "bots can be left out of the count")
	veh.pads.apply(rows.call("people"))
	veh.pads.step(1.0)
	game.tick({})
	_check(veh.all_vehicles().is_empty(), "too few people: nothing spawns", str(veh.all_vehicles().size()))
	game.vehicle_count_bots = true


## A remote client blows up a wreck, never a vehicle its pad took back.
func _wreck_or_taken_back(game: FcGame, veh: Node) -> void:
	var half: RefCounted = FcNetVehicles.new()
	half.bridge = {"game": game}
	var told: Array[bool] = []
	for pad: Dictionary in FcNetVehicles.mirrored(veh.pads):
		var live: Object = veh.pads.vehicle_of(str(pad["id"]))
		var mirror: RefCounted = live.get_script().new()
		mirror.def = live.def
		mirror.node = Node3D.new()
		add_child(mirror.node)
		var wire: GSNetBehaviour = FcVehicleNet.new()
		wire.vehicle = mirror
		wire.pads = veh.pads
		wire.pad_id = str(pad["id"])
		wire.owner_node = veh
		wire.call(&"_register_net_vars")
		wire.pull()
		half._draw(wire)
		_check(mirror.alive and not mirror.meta.has("wrecked"), "the mirror is there")
		if told.is_empty():
			veh.spawner.destroy(live.instance_id)
		else:
			veh.spawner.remove(live.instance_id)
		wire.pull()
		half._draw(wire)
		_check(not mirror.alive, "and gone with its vehicle")
		told.append(bool(mirror.meta.get("wrecked", true)))
		mirror.node.free()
		wire.free()
	_check(told == [true, false], "a client is told a wreck from one taken back", str(told))


## A client without a definition reads that vehicle with a stand-in, so the stand-in's wire layout is
## the real one's for every definition: same properties, types and widths, in the same order.
func _unknown_definition(veh: Node) -> void:
	var differ: Array = []
	var seen := 0
	for def: Object in veh.catalogue.vehicles:
		var id: StringName = def.id
		var real := _layout(def)
		var mounted: int = (def.meta.get("mounts", []) as Array).size()
		if real != _layout(FcNetVehicles.stand_in(id, def.seats.size(), mounted)):
			differ.append(id)
		seen += 1
	_check(seen > 1 and differ.is_empty(), "a vehicle a client does not know is read with the server's layout",
			"%d definitions, differ %s" % [seen, differ])


func _layout(def: Object) -> Array:
	var instance: RefCounted = load("res://addons/gs_vehicle/core/gs_vehicle_instance.gd").new()
	instance.def = def
	var wire: GSNetBehaviour = FcVehicleNet.new()
	wire.vehicle = instance
	wire.mounts = load("res://addons/gs_vehicle/runtime/gs_vehicle_mounts.gd").new()
	wire.mounts.setup(instance)
	wire.call(&"_register_net_vars")
	var out: Array = []
	for one: GSNetVar in wire.net_vars:
		out.append([one.property, one.type, one.bit_width, one.interpolate])
	wire.free()
	return out


## The start menu's "Allow vehicles": off by default, on the play page, saved for the next launch, and what turns a match's vehicles on.
func _start_menu_toggle(game: FcGame) -> void:
	var context: Dictionary = load("res://addons/gs_menu/launch/gs_native_start.gd").context_from(JSON.parse_string(FileAccess.get_file_as_string("res://game/start.json")))
	# A game id of its own, so the check does not touch what the player saved.
	context["game_id"] = "fc-check-vehicles"
	context["api_base"] = "http://127.0.0.1:9"
	var memory: GDScript = load("res://addons/gs_menu/start/gs_start_memory.gd")
	memory.call(&"store", "fc-check-vehicles", memory.get(&"OPTIONS"), {})
	var first := await _play_page(context)
	var toggle := (first.play.get(&"_options") as Dictionary).get("fc_vehicles") as Button
	if not _check(toggle != null and not toggle.button_pressed and toggle.is_visible_in_tree(), "Allow vehicles is a button on the play page, off by default"):
		first.menu.queue_free()
		return
	toggle.button_pressed = true
	first.menu.queue_free()
	var second := await _play_page(context)
	_check(((second.play.get(&"_options") as Dictionary)["fc_vehicles"] as Button).button_pressed, "turned on, it is still on in the next launch's menu")
	var choice: GDScript = load("res://addons/gs_menu/launch/gs_native_choice.gd")
	choice.call(&"publish", choice.call(&"of", second.play.call(&"options")))
	game.vehicles_on = false
	game.sync_vehicles()
	FcSimHost.apply_start(game, &"tdm")
	_check(game.vehicles_on and game.vehicles != null, "and the match it starts has vehicles")
	choice.call(&"clear")
	second.menu.queue_free()
	memory.call(&"store", "fc-check-vehicles", memory.get(&"OPTIONS"), {})


func _play_page(context: Dictionary) -> Dictionary:
	var menu: Control = load("res://addons/gs_menu/start/gs_start_menu.gd").new()
	menu.size = Vector2(1152, 648)
	add_child(menu)
	menu.call(&"setup", context)
	await get_tree().process_frame
	menu.call(&"open_page", "play", {"mode": "solo"})
	var play: Control = menu.call(&"_view", "play")
	for i in 30:
		await get_tree().process_frame
	return {"menu": menu, "play": play}


## Long enough for a bot to be chosen (a bot that gave up rests) while it is kept in reach.
func _hold_beside(game: FcGame, veh: Node, bot: FcPlayer, vehicle: Object) -> void:
	for i in TICK_RATE * 6:
		if veh.vehicle_of_player(bot.player_id) != null:
			return
		bot.controller.teleport(vehicle.position() + Vector3(3.0, 0.0, 0.0), 0.0, 0.0)
		bot.position = bot.controller.state.position
		game.tick({})


## One vehicle through its net entity: the position as one grid value under the sync specs' three
## names, and the seats a client fills from the riders.
func _test_wire(game: FcGame, veh: Node, jet: Object) -> void:
	var wire: GSNetBehaviour = FcVehicleNet.new()
	wire.vehicle = jet
	wire.pads = veh.pads
	wire.pad_id = "jet"
	wire.owner_node = veh
	wire.call(&"_register_net_vars")
	wire.pull()
	var at: Vector3 = jet.node.global_position
	_check(wire.values[&"net_position"] == at and wire.get(&"net_y") == at.y and not wire.values.has(&"net_x"), "the position is one value on the wire")
	var half: RefCounted = FcNetVehicles.new()
	half.bridge = {"game": game}
	var held: Dictionary = veh.seated[1]
	veh.seated.erase(1)
	half._draw(wire)
	_check(veh.seated.has(1) and veh.seated[1].seat == &"pilot", "a client seats the rider")
	var first: Dictionary = veh.seated[1]
	half._draw(wire)
	_check(is_same(veh.seated[1], first), "an unchanged rider is not seated again")
	veh.seated.erase(1)
	half._draw(wire)
	_check(veh.seated.has(1), "a seat somebody else emptied is filled again")
	wire.values[wire.riders[0]] = 0
	half._draw(wire)
	_check(not veh.seated.has(1) and jet.occupants.is_empty(), "a rider who got out is unseated")
	veh.seated[1] = held
	jet.occupants[&"pilot"] = &"1"
	wire.free()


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


## On open flat ground, through a player's own commands: the jet takes off with one pull of the mouse that then
## stops, and the tank turns where it stands.
func _handling(game: FcGame, veh: Node) -> void:
	Engine.physics_ticks_per_second = TICK_RATE
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 2.0, 6000.0)
	shape.shape = box
	ground.add_child(shape)
	add_child(ground)
	ground.position = Vector3(3000.0, -1.0, 0.0)
	veh.pads.apply([
		{"id": "runway", "vehicle": "jet", "pos": [2950.0, 2.0, 2800.0]},
		{"id": "pivot", "vehicle": "tank", "pos": [3100.0, 2.0, 1100.0]},
		{"id": "wheelie", "vehicle": "motorcycle", "pos": [3150.0, 2.0, 1100.0]},
		{"id": "dash", "vehicle": "humvee", "pos": [2900.0, 2.0, 1100.0]},
	])
	veh.pads.step(1.0)
	for i in TICK_RATE * 2:
		game.tick({})
		await get_tree().physics_frame
	var jet: Object = null
	var tank: Object = null
	for v: Object in veh.all_vehicles():
		if v.def.id == &"jet" and v.node.global_position.x > 2000.0:
			jet = v
		elif v.def.id == &"tank":
			tank = v
	if not _check(jet != null and tank != null, "the runway jet and the tank spawn"):
		return

	await _flight(game, veh, jet)
	await _tank_drive(game, veh, tank)
	await _wheelie(game, veh)
	await _humvee_dash(game, veh)
	await _sky_box()
	_paced_pads()


func _flight(game: FcGame, veh: Node, jet: Object) -> void:
	var _p := game.add_player(2, "Ace")
	if _check(veh.board(game.player_for(2), jet, &"pilot"), "a second pilot boards"):
		var move := GSFpsCommand.new()
		move.move = Vector2(0.0, 1.0)
		var start: Vector3 = jet.position()
		var run := -1.0
		var lift_speed := 0.0
		var top: float = start.y
		for i in TICK_RATE * 30:
			# Pull up once rolling fast: 8 degrees of mouse over half a second, over and over only while level.
			if jet.speed() > 55.0 and jet.node.global_basis.z.y > -0.17:
				move.pitch = minf(move.pitch + 0.25, 40.0)
			game.tick({2: [move, GSWeaponCommand.new()]})
			await get_tree().physics_frame
			top = maxf(top, jet.position().y)
			if run < 0.0 and jet.position().y > start.y + 5.0:
				run = start.distance_to(jet.position())
				lift_speed = jet.speed()
			if top > start.y + 40.0:
				break
		_check(run > 0.0 and run < 600.0 and top > start.y + 40.0, "the jet takes off and climbs",
			"airborne after %.0f m at %.0f m/s, rose %.0f m, speed %.0f, up.y %.2f" % [run, lift_speed, top - start.y, jet.speed(), jet.node.global_basis.y.y])
		await _land(game, jet, move, start.y)


func _tank_drive(game: FcGame, veh: Node, tank: Object) -> void:
	var _d := game.add_player(3, "Driver")
	if _check(veh.board(game.player_for(3), tank, &"driver"), "a driver boards the tank"):
		var move := GSFpsCommand.new()
		move.move = Vector2(1.0, 0.0)
		var turned := 0.0
		var last: float = tank.node.global_basis.get_euler().y
		for i in TICK_RATE * 4:
			game.tick({3: [move, GSWeaponCommand.new()]})
			await get_tree().physics_frame
			var now: float = tank.node.global_basis.get_euler().y
			if i >= TICK_RATE * 2:
				turned += angle_difference(last, now)
			last = now
		var rate := absf(rad_to_deg(turned)) / 2.0
		_check(rate > 25.0 and rate < 60.0, "the tank pivots where it stands", "%.1f deg/s" % rate)
		move.move = Vector2(0.0, 1.0)
		for i in TICK_RATE * 5:
			game.tick({3: [move, GSWeaponCommand.new()]})
			await get_tree().physics_frame
		move.move = Vector2(1.0, 1.0).normalized()
		var rolling: float = tank.speed()
		turned = 0.0
		last = tank.node.global_basis.get_euler().y
		for i in TICK_RATE * 2:
			game.tick({3: [move, GSWeaponCommand.new()]})
			await get_tree().physics_frame
			var now: float = tank.node.global_basis.get_euler().y
			turned += angle_difference(last, now)
			last = now
		_check(rolling > 8.0 and absf(rad_to_deg(turned)) > 30.0, "the tank turns while driving",
			"%.0f deg in 2 s from %.1f to %.1f m/s" % [absf(rad_to_deg(turned)), rolling, tank.speed()])


## Down again from where the climb left it: hold a sink rate by asking for a stick position, brake once on the ground.
## The game turns mouse travel into the stick (with a hold), so the travel is worked back from the stick wanted.
func _land(game: FcGame, jet: Object, move: GSFpsCommand, ground_y: float) -> void:
	var worst := 0.0
	var touched := -1.0
	var stick := 0.0
	var trim := 0.0
	for i in TICK_RATE * 100:
		var height: float = jet.position().y - ground_y
		var sink: float = jet.node.linear_velocity.y
		var nose := rad_to_deg(asin(clampf(-jet.node.global_basis.z.y, -1.0, 1.0)))
		if touched < 0.0 and height < 0.5:
			touched = jet.speed()
		if touched < 0.0:
			var wanted := -4.0 if height > 8.0 else -1.5
			trim = clampf(trim + (wanted - sink) * 0.004, -8.0, 8.0)
			var target := clampf((wanted - sink) * 0.8 + trim, -8.0, 10.0)
			var rate := rad_to_deg(jet.node.angular_velocity.dot(jet.node.global_basis.x))
			var asked := clampf((target - nose) * 0.06 - rate * 0.02, -1.0, 1.0)
			var travel: float = (asked - stick * FcVehicles.JET_STICK[1]) / FcVehicles.JET_STICK[0]
			stick = asked
			# A jump this big is thrown away by the game: re-centres the look without touching the stick.
			if absf(move.pitch + travel) > 60.0:
				move.pitch = 0.0
			else:
				move.pitch += travel
			move.move = Vector2(0.0, -1.0 if jet.speed() > 62.0 else (1.0 if jet.speed() < 55.0 else 0.0))
			worst = minf(worst, sink)
		else:
			move.move = Vector2(0.0, -1.0)
		game.tick({2: [move, GSWeaponCommand.new()]})
		await get_tree().physics_frame
		if touched >= 0.0 and jet.speed() < 10.0:
			break
	var alive: bool = jet.node != null and jet.is_alive()
	_check(alive and touched > 0.0 and jet.speed() < 10.0 and jet.node.global_basis.y.y > 0.9, "the jet lands and rolls to a stop",
		"touched down at %.0f m/s, worst sink %.1f m/s, now %.0f m/s, height %.1f, up.y %.2f" % [touched, worst, jet.speed(), jet.position().y - ground_y, jet.node.global_basis.y.y])


## The humvee gets going: from rest to 15 m/s inside 4 s.
func _humvee_dash(game: FcGame, veh: Node) -> void:
	var humvee: Object = null
	for v: Object in veh.all_vehicles():
		if v.def.id == &"humvee" and v.node.global_position.x > 2000.0:
			humvee = v
	var _d := game.add_player(5, "Dash")
	if not _check(humvee != null and veh.board(game.player_for(5), humvee, &"driver"), "a driver boards the humvee"):
		return
	var move := GSFpsCommand.new()
	move.move = Vector2(0.0, 1.0)
	var took := -1.0
	for i in TICK_RATE * 8:
		game.tick({5: [move, GSWeaponCommand.new()]})
		await get_tree().physics_frame
		if humvee.speed() >= 15.0:
			took = float(i + 1) / TICK_RATE
			break
	_check(took > 0.0 and took < 4.0, "the humvee pulls away", "0 to 15 m/s in %.1f s, at %.1f m/s" % [took, humvee.speed()])


## A wheelie stays a wheelie, and a rider can get off a machine that is standing on its tail.
## A Source map's sky box: an aircraft flies through its walls and still stands on its floor.
func _sky_box() -> void:
	var world := StaticBody3D.new()
	for hull: AABB in [AABB(Vector3(8000, -1, -20), Vector3(40, 1, 40)), AABB(Vector3(8020, 0, -20), Vector3(1, 40, 40))]:
		var points := PackedVector3Array()
		for n in 8:
			points.append(hull.get_endpoint(n))
		var convex := ConvexPolygonShape3D.new()
		convex.points = points
		var shape := CollisionShape3D.new()
		shape.shape = convex
		shape.set_meta(&"hull_kind", "sky")
		world.add_child(shape)
	add_child(world)
	var bodies: Array[RigidBody3D] = []
	for z: float in [-5.0, 5.0]:
		var body := RigidBody3D.new()
		var shape := CollisionShape3D.new()
		shape.shape = BoxShape3D.new()
		body.add_child(shape)
		body.position = Vector3(8010, 3, z)
		body.linear_velocity = Vector3(20, 0, 0)
		add_child(body)
		bodies.append(body)
	var air := AirSpace.new()
	add_child(air)
	var opened: bool = air.open(world, bodies[0])
	for i in TICK_RATE:
		await get_tree().physics_frame
	_check(opened and bodies[0].position.x > 8022.0 and bodies[1].position.x < 8020.0,
		"an aircraft passes the sky box wall that stops anything else", "%s, %s" % [bodies[0].position, bodies[1].position])
	_check(bodies[0].position.y > 0.0 and not air.lost(bodies[0].position) and air.lost(Vector3(8020, -40, 0)),
		"the sky box floor still holds it, and only under the map or far out is it lost", "%s" % bodies[0].position)
	for node: Node in [air, world, bodies[0], bodies[1]]:
		node.queue_free()


## A large map's pads open with its server: two sides' pairs together, and never the lot at 16 players.
func _paced_pads() -> void:
	var made: Array = []
	for i in 34:
		made.append({"id": "p-%d" % i, "vehicle": "v%d" % (i >> 1), "team": "1" if i % 2 == 0 else "2",
			"min_players": 0 if i < 4 else 12})
	PlacePads._pace(made)
	var open_at := func(players: int) -> int:
		return made.filter(func(pad: Dictionary) -> bool: return pad["min_players"] <= players).size()
	var paired := true
	for i in range(0, 34, 2):
		paired = paired and made[i]["min_players"] == made[i + 1]["min_players"]
	_check(open_at.call(1) == 4 and open_at.call(16) == 12 and open_at.call(32) == 20 and open_at.call(60) == 34 and paired,
		"a big map's pads open a pair at a time as players join", "%s" % [made.map(func(pad: Dictionary) -> int: return pad["min_players"])])


func _wheelie(game: FcGame, veh: Node) -> void:
	var bike: Object = null
	for v: Object in veh.all_vehicles():
		if v.def.id == &"motorcycle" and v.node.global_position.x > 2000.0:
			bike = v
	var _r := game.add_player(4, "Rider")
	if not _check(bike != null and veh.board(game.player_for(4), bike, &"rider"), "a rider boards the motorcycle"):
		return
	var move := GSFpsCommand.new()
	move.move = Vector2(0.0, 1.0)
	move.buttons |= GSFpsCommand.BUTTON_CROUCH
	var highest := 0.0
	for i in TICK_RATE * 4:
		game.tick({4: [move, GSWeaponCommand.new()]})
		await get_tree().physics_frame
		highest = maxf(highest, rad_to_deg(asin(clampf(-bike.node.global_basis.z.y, -1.0, 1.0))))
	move.buttons = 0
	move.move = Vector2.ZERO
	for i in TICK_RATE * 4:
		game.tick({4: [move, GSWeaponCommand.new()]})
		await get_tree().physics_frame
	_check(highest > 8.0 and highest < 55.0 and bike.node.global_basis.y.y > 0.9, "the motorcycle wheelies and comes down",
		"peak %.0f deg, up.y after %.2f" % [highest, bike.node.global_basis.y.y])
	var body: RigidBody3D = bike.node
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.freeze = true
	bike.node.global_basis = Basis(Vector3.RIGHT, deg_to_rad(68.0))
	bike.node.global_position += Vector3.UP * 0.6
	await get_tree().physics_frame
	var out: GSResult = veh.spawner.ride.exit(bike, &"4")
	_check(out.ok, "a rider gets off a motorcycle standing on its tail", str(out.error))


## A map that carries its own world keeps the map repo's default pads.
func _pads_home() -> void:
	var at := "user://pads_home"
	for folder in ["own/m", "repo/m"]:
		DirAccess.make_dir_recursive_absolute(at.path_join(folder))
	var own := at.path_join("own/m/m.json")
	var kept := at.path_join("repo/m/m.json")
	DirAccess.remove_absolute(own.get_basename() + ".pads.json")
	FileAccess.open(kept.get_basename() + ".pads.json", FileAccess.WRITE).store_string("{}")
	var roots := [at.path_join("repo")]
	_check(FcMapEdit.pads_home(own, "m", roots) == kept, "a map's own world without pads takes the map repo's")
	FileAccess.open(own.get_basename() + ".pads.json", FileAccess.WRITE).store_string("{}")
	_check(FcMapEdit.pads_home(own, "m", roots) == own, "and keeps its own pads when it has them")

extends GSGameCheckSuite

## People around the vehicles: getting in and out, somebody run over, and a bot that walks to a vehicle round the
## walls instead of into them.
## Run: [code]godot --headless --path . res://examples/headless_vehicle_people.tscn[/code]

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcBots := preload("../game/fc_bots.gd")

const TICK_RATE := 64
const DRIVER := 1
const PILOT := 11
const GUNNER := 12
const SHOOTER := 13
const WALKER := 2
const BOT := FcGame.BOT_SESSION_BASE + 1
const FcContent := preload("../game/fc_content.gd")
const FcAvatars := preload("../game/fc_avatars.gd")
const FcTeamBodies := preload("../game/fc_team_bodies.gd")
const MAN := 14
const BODY_DIR := "res://assets/team_bodies"
## Top of the Humvee's roof plate at the gun ring, metres in the vehicle's own frame.
const HUMVEE_ROOF := 0.72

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
		await _test_natives()
		await _test_bot_walk()
		await _test_gunners()
		await _test_helicopter()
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
	veh._walk.run_over(veh.people, 1.0 / TICK_RATE, GSDamage, FcContent.DAMAGE_WORLD)
	_check(walker.health.health == full, "a parked car hurts nobody")
	car.body().linear_velocity = -car.node.global_basis.z * 15.0
	var wheel := driver.health.health
	var killers: Array = []
	var note := func(damage: GSDamage) -> void: killers.append([damage.attacker, damage.victim, damage.weapon_id])
	game.combat.damage_applied.connect(note)
	veh._walk.run_over(veh.people, 1.0 / TICK_RATE, GSDamage, FcContent.DAMAGE_WORLD)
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


## The vehicle paths are gs-sim's, and answer what the scripts they replaced did.
func _test_natives() -> void:
	var api: Script = load("res://addons/gs_sim/gs_sim_api.gd") if ResourceLoader.exists("res://addons/gs_sim/gs_sim_api.gd") else null
	if not ClassDB.class_exists(&"GSSimVehicleCraft") or api == null or not ClassDB.class_exists(&"GSSimVehicleMatch"):
		_check(false, "gs-sim has the vehicle match", "needs level 179")
		return
	var car: Object = await _humvee(game.map.spawns[0].origin)
	if not _check(car != null, "a humvee for the native checks"):
		return
	veh._probe_natives()
	# Loaded here and not preloaded: fc_vehicles 0 loads no vehicle script.
	var ride: GDScript = load("res://game/fc_vehicle_input.gd")
	var wire: Object = ClassDB.instantiate(&"GSSimVehicleWire") if ClassDB.class_exists(&"GSSimVehicleWire") else null
	var missing := [ride.rider, veh._rides, veh._crowd, veh.people._crowd, wire].map(func(one: Variant) -> bool: return one == null)
	if not _check(not missing.has(true), "the vehicle paths run native by default", "rider match crowd feet wire missing: %s" % [missing]):
		return
	_parity_drive(car)
	_parity_crowd(car)
	_parity_shots(car)
	_parity_wire(car, wire)
	if not _check(ride.rider_frame != null, "the rider frame calls run native by default"):
		return
	_parity_still()
	_parity_seat(ride, car)
	_parity_mounts(car)
	_parity_eye(car)
	await _parity_sound(car)


func _parity_still() -> void:
	var move := GSFpsCommand.new()
	move.yaw = 71.0
	move.pitch = 3.0
	move.move = Vector2.ONE
	move.buttons = 7
	var held := GSWeaponCommand.new()
	held.slot = 2
	held.yaw = 12.0
	held.pitch = 4.0
	held.buttons = 3
	var quiet := GSFpsCommand.new()
	var fire := GSWeaponCommand.new()
	fire.buttons = 1
	ClassDB.instantiate(&"GSSimVehicleRider").still(move, quiet, held, fire)
	var made: Array = [quiet.move, quiet.yaw, quiet.pitch, quiet.buttons, fire.slot, fire.yaw, fire.pitch, fire.buttons]
	_check(made == [Vector2.ZERO, 71.0, 3.0, 0, 2, 12.0, 4.0, 0], "the still command keeps only the look", str(made))


func _parity_seat(ride: GDScript, car: Object) -> void:
	var rider: Object = ride.rider_frame
	var seat: Object = car.def.seats[0]
	var native: Vector3 = ride.seat_position(car, seat.id)
	var a := Node3D.new()
	var b := Node3D.new()
	add_child(a)
	add_child(b)
	rider.seated(a, car.node, seat.attach_path, seat.seat_offset, 0.4, 90.0)
	var on: Node3D = car.node.get_node_or_null(seat.attach_path) if not str(seat.attach_path).is_empty() else null
	var script: Vector3 = (on if on != null else car.node).global_transform * seat.seat_offset
	var hull: Basis = car.node.global_basis.orthonormalized()
	b.global_basis = hull * Basis(Vector3.UP, deg_to_rad(90.0))
	b.global_position = script - hull.y * 0.4
	_check(native.is_equal_approx(script), "the seat is in the same place", "%s %s" % [native, script])
	_check(a.global_transform.is_equal_approx(b.global_transform), "a rider is put on it the same way")
	var camera := Camera3D.new()
	add_child(camera)
	camera.global_position = car.node.global_position + Vector3(0.0, 2.0, 8.0)
	var muzzle: Transform3D = car.node.global_transform
	muzzle.origin = car.node.global_position + Vector3.UP
	var far := muzzle.origin - muzzle.basis.z * 200.0
	var shown := {"gun_mark": Vector2.ZERO}
	var turn: Vector3 = car.node.global_basis.get_euler()
	rider.hud(shown, car.node, car.health, car.def.max_health, 0.5, 9.0)
	_check(not shown.has("gun_mark") and is_equal_approx(shown.health, car.health / car.def.max_health)
		and is_equal_approx(shown.hull_yaw, turn.y) and is_equal_approx(shown.pitch, turn.x) and is_equal_approx(shown.roll, turn.z)
		and is_equal_approx(shown.view_yaw, 0.5) and is_equal_approx(shown.speed, 9.0)
		and is_equal_approx(shown.altitude, car.node.global_position.y), "the HUD numbers match", str(shown))
	rider.hud_gun(shown, camera, muzzle, 0.25, 17, true)
	var marked: bool = shown.has("gun_mark")
	_check(shown.ammo == 17 and shown.reload == 1.0 and is_equal_approx(shown.turret_yaw, turn.y + 0.25)
		and marked == not camera.is_position_behind(far)
		and (not marked or shown.gun_mark.is_equal_approx(camera.unproject_position(far))), "and the gun's", str(shown))
	camera.free()
	a.free()
	b.free()


func _parity_mounts(car: Object) -> void:
	var script: GDScript = load("res://addons/gs_vehicle/runtime/gs_vehicle_mounts.gd")
	var held: RefCounted = veh.mounts.get(car.instance_id)
	if not _check(held != null and script._wire_native() != null, "mount rows go native by default"):
		return
	var sent: GSNetBehaviour = load("res://game/fc_vehicle_net.gd").new()
	sent.vehicle = car
	sent.mounts = held
	sent._register_net_vars()
	var rows: PackedFloat64Array = held._rows.duplicate()
	var rounds: PackedInt32Array = held._ammo.duplicate()
	held._rows[0] = -1.3
	held._rows[1] = 0.21
	var pulled: Array = []
	var applied: Array = []
	for native: bool in [true, false]:
		script.native_step = native
		held.pull(sent)
		pulled.append(sent.values.duplicate())
	for spec: Dictionary in held.specs():
		sent.values[spec.property] = 1234
	for native: bool in [true, false]:
		script.native_step = native
		held._rows = rows.duplicate()
		held._ammo = rounds.duplicate()
		held.apply(sent)
		applied.append([held._rows.duplicate(), held._ammo.duplicate()])
	script.native_step = true
	held._rows = rows
	held._ammo = rounds
	_check(pulled[0] == pulled[1] and not held.specs().is_empty(), "mounts go on the wire the same", str(pulled))
	_check(applied[0] == applied[1] and applied[0][1][0] == 1233, "and come off it the same", str(applied))
	sent.free()


func _parity_eye(car: Object) -> void:
	var script: GDScript = load("res://addons/gs_vehicle/client/gs_vehicle_camera.gd")
	var differ := PackedStringArray()
	var native_used := true
	for flies: bool in [false, true]:
		var fast: RefCounted = script.new()
		var slow: RefCounted = script.new()
		for first: bool in [false, true]:
			fast.mode = script.FIRST if first else script.THIRD
			slow.mode = fast.mode
			for yaw: float in [0.4, 2.9]:
				script.native_eye = true
				var a: Transform3D = fast.view(car.def, car.node, car.def.seats[0].id, yaw, -0.3, 0.05, flies).transform
				native_used = native_used and fast._eye != null
				script.native_eye = false
				var b: Transform3D = slow.view(car.def, car.node, car.def.seats[0].id, yaw, -0.3, 0.05, flies).transform
				if not a.is_equal_approx(b):
					differ.append("flies %s first %s: %s %s" % [flies, first, a, b])
	script.native_eye = true
	_check(native_used and differ.is_empty(), "the camera runs native and lands where the script's does", ", ".join(differ))


func _parity_sound(car: Object) -> void:
	var script: GDScript = load("res://addons/gs_vehicle/client/gs_vehicle_audio.gd")
	# The humvee has no rotor: lend it one so the helicopter's loop is compared as well.
	var sounds: Dictionary = car.def.meta["audio"]
	sounds["rotor"] = sounds["engine_idle"]
	var both: Array = []
	for _i in 2:  # gs-vehicle has no script mixer any more: two native ones must play the same
		var audio: Node3D = script.new()
		add_child(audio)
		audio.global_position = car.node.global_position
		audio.setup(car.def)
		audio.set_ground(&"road")
		both.append(audio)
	sounds.erase("rotor")
	_check(both[0]._loops[7] != null, "the lent rotor loads")
	_check(both[0]._mix != null and both[1]._mix != null, "vehicle sound mixes native")
	var differ := PackedStringArray()
	for step: Array in [[0.0, 0.0, false], [0.0, 1.0, true], [6.0, 1.0, true], [18.0, 1.0, true], [30.0, 0.2, true], [4.0, 0.0, false]]:
		for i in 8:
			for audio: Node3D in both:
				audio.update(step[0], step[1], step[2], 0.1)
			for loop in both[0]._loops.size():
				var a: AudioStreamPlayer3D = both[0]._loops[loop]
				var b: AudioStreamPlayer3D = both[1]._loops[loop]
				if a == null:
					continue
				if a.playing != b.playing or (a.playing and not (is_equal_approx(a.volume_db, b.volume_db) and is_equal_approx(a.pitch_scale, b.pitch_scale))):
					differ.append("%s loop %d: %s %.3f %.3f, %s %.3f %.3f" % [step, loop, a.playing, a.volume_db, a.pitch_scale, b.playing, b.volume_db, b.pitch_scale])
	_check(differ.is_empty() and both[0].played == both[1].played and not both[0].played.is_empty(),
		"and two mixers play the same", "%s %s %s" % [both[0].played, both[1].played, differ.slice(0, 4)])
	for audio: Node3D in both:
		audio.free()
	await _ticks(1)


## A whole rider's tick: the command the hull gets, the stick of a jet, and the still command left for the body.
func _parity_drive(car: Object) -> void:
	var move := GSFpsCommand.new()
	move.yaw = 213.0
	move.pitch = -8.0
	move.move = Vector2(0.4, 1.5)
	move.buttons = GSFpsCommand.BUTTON_JUMP | GSFpsCommand.BUTTON_SPRINT
	_put(DRIVER, car.position() + car.node.global_basis.x * 3.0)
	if not _check(veh.board(game.player_for(DRIVER), car, car.def.seats[0].id), "the driver gets in for the drive check"):
		return
	var category: StringName = car.def.category
	for air: bool in [false, true]:
		car.def.category = &"air" if air else category
		veh.seated[DRIVER].merge({"yaw": 190.0, "pitch": 2.0, "roll": 0.3, "stick": -0.2}, true)
		var commands := {DRIVER: [move, GSWeaponCommand.new()]}
		var fired: Array[bool] = []
		var out: Array = veh._rides.ride(veh.spawner, veh.seated, commands, veh.mounts, game.players(), veh.all_vehicles(),
				game.BOT_SESSION_BASE, func(_vehicle: Object, _id: int, _round: Dictionary) -> void: fired.append(true))
		_check(out[0].is_empty() and out[1].is_empty() and fired.is_empty(), "a riding human is neither gone, a bot nor firing", str(out))
		var still: GSFpsCommand = commands[DRIVER][0]
		_check(still.move == Vector2.ZERO and still.buttons == 0, "the body under the rider is still")
		var told: Object = car.command
		_check(is_equal_approx(told.throttle, 1.0) and told.handbrake and told.boost, "the keys reach the hull",
				"%s %s %s" % [told.throttle, told.handbrake, told.boost])
	car.def.category = category
	var held: Dictionary = veh.seated[DRIVER]
	# 23 degrees right and 10 down at a quarter a degree pin both axes, whatever was left of them.
	_check(is_equal_approx(held.roll, -1.0) and is_equal_approx(held.stick, -1.0), "the jet stick remembers the pull", str(held))
	_check(is_equal_approx(held.yaw, 213.0) and is_equal_approx(held.pitch, -8.0), "and where the look was", str(held))
	veh.spawner.ride.exit(car, StringName(str(DRIVER)), true)
	veh._unseat(DRIVER)


func _parity_crowd(car: Object) -> void:
	_put(DRIVER, car.position() + car.node.global_basis.x * 10.0)
	_put(WALKER, car.position() + car.node.global_basis.x * 20.0)
	var pair: Array = veh.people._crowd.on_foot(game.players(), veh.seated)
	var ids := PackedInt64Array()
	var feet := PackedVector3Array()
	for player: Variant in game.players():
		if player.is_alive() and not veh.seated.has(player.player_id):
			ids.append(player.player_id)
			feet.append(player.position)
	_check(pair[0] == ids and pair[1] == feet and not ids.is_empty(), "who is on foot matches", "%s %s" % [pair[0], ids])
	var native: Variant = veh._enemy_of(DRIVER, car.position())
	var best: Variant = null
	for player: Variant in game.players():
		if player.player_id == DRIVER or not player.is_alive() or (game.team_of(DRIVER) > 0 and game.team_of(player.player_id) == game.team_of(DRIVER)):
			continue
		if best == null or car.position().distance_squared_to(player.position) < car.position().distance_squared_to(best):
			best = player.position
	_check(native == (null if best == null else best + Vector3.UP), "the nearest enemy matches", "%s %s" % [native, best])


func _parity_shots(car: Object) -> void:
	var middle: Vector3 = car.node.global_transform * car.hull().get_center()
	var shot := GSShot.new()
	# Nobody seated and no side, from straight above and under the roof: nothing spares the car or blocks it.
	shot.attacker = 999999
	shot.origin = middle + Vector3.UP * 2.3
	shot.direction = (middle - shot.origin).normalized()
	shot.pellets = [shot.direction, Vector3.RIGHT, shot.direction]
	shot.max_range = 100.0
	shot.damage = 5.0
	var health: float = car.health
	veh._walk.shoot(veh, [shot])
	var native: float = health - car.health
	car.health = health
	var scale := float(car.def.meta.get("bullet_scale", veh.BULLET_SCALE))
	_check(is_equal_approx(native, 2.0 * shot.damage * scale), "two of three pellets hurt the hull", "%s, scale %s" % [native, scale])


func _parity_wire(car: Object, wire: Object) -> void:
	var sent: GSNetBehaviour = load("res://game/fc_vehicle_net.gd").new()
	sent.vehicle = car
	sent.owner_node = veh
	sent.pads = veh.pads
	sent.pad_id = "one"
	sent._register_net_vars()
	var native: Dictionary = sent.values.duplicate()
	car.body().linear_velocity = -car.node.global_basis.z * 12.0
	car.meta["horn"] = 3
	wire.pull(car, native, sent.riders)
	# The addon's own script is the reference; the horn and the riders are the game's.
	sent._sync.pull(car, sent)
	var differ := PackedStringArray()
	for key: StringName in [&"net_position", &"net_orientation", &"net_speed", &"net_steering", &"net_health",
			&"net_occupancy"]:
		var a: Variant = native.get(key)
		var b: Variant = sent.values.get(key)
		# The two quaternions are the same maths in two builds: equal to a float's last bit, not identical.
		if not (a.is_equal_approx(b) if a is Quaternion else a == b):
			differ.append("%s %s %s" % [key, a, b])
	_check(differ.is_empty(), "what goes on the wire matches", ", ".join(differ))
	_check(native.get(&"net_horn") == 3, "the horn goes along", str(native.get(&"net_horn")))
	car.body().linear_velocity = Vector3.ZERO
	var at: Transform3D = car.node.global_transform
	var health: float = car.health
	sent.values[&"net_present"] = true
	sent.values[&"net_position"] = at.origin + Vector3(1.0, 2.0, 3.0)
	sent.values[&"net_orientation"] = Quaternion(Vector3.UP, 0.7)
	sent.values[&"net_health"] = 40
	sent.values[&"net_speed"] = 72
	_check(wire.draw(car, sent.values), "the native draw shows it")
	var drawn := [car.node.global_transform, car.health, car.meta["speed"], car.meta["horn"], car.alive, car.node.visible]
	car.node.global_transform = at
	car.health = health
	load("res://addons/gs_vehicle/net/gs_vehicle_net_sync.gd").apply(car.node, sent)
	_check(drawn[0].is_equal_approx(car.node.global_transform), "drawn where the script draws it")
	_check(is_equal_approx(drawn[1], 0.4 * car.def.max_health) and is_equal_approx(drawn[2], 20.0) and drawn[3] == 3
		and drawn[4] and drawn[5], "with health, speed and horn", str(drawn.slice(1)))
	car.node.global_transform = at
	car.health = health
	sent.free()


## Everybody on a mounted gun has both hands on its grips wherever it points, and
## stands or sits where a body fits; a rider without one holds nothing.
func _test_gunners() -> void:
	game.add_player(MAN, "Man")
	await _ticks(2)
	var man := game.player_for(MAN)
	var view: Node = load("res://game/fc_vehicle_client.gd").new()
	view.client = {"game": game}
	add_child(view)
	view.set_process(false)
	var ffa := FcTeamBodies._ffa
	# The soldiers players wear, when the pack is fetched here, and the short-armed stand-in they fall back to.
	for body: String in ["fc_swat", "fc_military", ""]:
		if body != "" and not FileAccess.file_exists(BODY_DIR + "/" + body + ".glb"):
			print("  SKIP %s on the guns: not fetched here" % body)
			continue
		var _registered := FcTeamBodies.register(body, BODY_DIR)
		FcTeamBodies._ffa = body != ""
		if man.body_mesh != null:
			man.remove_child(man.body_mesh)
			man.body_mesh.free()
			man.body_mesh = null
			man.figure = null
		# The stock look of this player's own key: any other counts as their choice, and no soldier is dealt over it.
		man.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(FcTeamBodies.look_key(MAN) if body != "" else &"nine"))
		var who := body if body != "" else "stand-in"
		_check(man._team_worn == (body + "|ffa" if body != "" else ""), "%s: is what the gunner wears" % who, man._team_worn)
		for id: String in ["humvee", "tank", "gunboat", "heli"]:
			veh.pads.apply([{"id": "gun", "vehicle": id, "pos": [0.0, 1.6, 0.0]}])
			await _ticks(TICK_RATE)
			var vehicle: Object = null
			for made: Object in veh.all_vehicles():
				if made.is_alive() and made.def.id == StringName(id):
					vehicle = made
			if not _check(vehicle != null and veh.board(man, vehicle, &"gunner"), "%s: a gunner boards" % id):
				continue
			if id != "heli":
				_in_hatch(view, man, vehicle, "%s %s" % [who, id])
			_gunner_hands(view, man, vehicle, "%s %s" % [who, id])
			if id == "humvee":
				_jolts(view, vehicle)
				veh.ask(MAN, 0)
				await _ticks(2)
				_check(veh.board(man, vehicle, &"front_passenger"), "humvee: a passenger boards")
				man.present(1.0 / 60.0)
				view._draw.pose_rider(MAN, man, vehicle, &"front_passenger")
				man.present(1.0 / 60.0)
				_check(not man.held_may_show() and man.figure.hold == 0 and not view._draw.has_hands(MAN), "humvee: a passenger holds no gun", "hold %s" % man.figure.hold)
			veh.ask(MAN, 0)
			await _ticks(2)
	var _reset := FcTeamBodies.register("", "")
	FcTeamBodies._ffa = ffa
	view.free()
	game.remove_player(MAN)


## The view jumps when the seat's gun fires, and only then.
func _jolts(view: Node, vehicle: Object) -> void:
	var camera := Camera3D.new()
	add_child(camera)
	var mounts: Object = veh.mounts[vehicle.instance_id]
	var rounds: PackedInt32Array = mounts._ammo.duplicate()
	view._held = load("res://game/fc_vehicle_readout.gd").seat_state(game, vehicle, &"gunner")
	view._rounds = 0
	view._camera._kick = 0.0
	view._walk.update(view, veh, vehicle, 0.0, camera, load("res://game/fc_vehicle_input.gd"))
	var still: float = view._camera._kick
	for i in mounts._ammo.size():
		mounts._ammo[i] -= 1
	view._walk.update(view, veh, vehicle, 0.0, camera, load("res://game/fc_vehicle_input.gd"))
	_check(still == 0.0 and view._camera._kick > 0.0, "a shot jolts the gunner's view",
			"%s then %s" % [still, view._camera._kick])
	mounts._ammo = rounds.duplicate()
	view._held = {}
	camera.queue_free()


## The drawn bones of a standing gunner, not the body's node: the figure's floor lift once stood the Humvee's on its
## own hull box, whole on the roof, with the node still exactly on the seat.
func _in_hatch(view: Node, man: Object, vehicle: Object, id: String) -> void:
	var y := _drawn_heights(view, man, vehicle)
	_check(man.figure.floor_lift == 0.0, "%s: the seat alone places a standing gunner" % id, "lifted %.3f m" % man.figure.floor_lift)
	if vehicle.def.id != &"humvee":
		return
	_check(maxf(y["Foot.R"], y["Foot.L"]) < HUMVEE_ROOF - 0.2 and y["Hips"] < HUMVEE_ROOF + 0.15,
			"%s: the drawn legs are inside the hatch" % id, str(y))
	# The stand-in is about 0.4 m shorter than the soldiers: only its head clears the roof.
	var short := id.begins_with("stand-in")
	_check(y["Head"] > HUMVEE_ROOF + (0.0 if short else 0.3)
			and (short or minf(y["UpperArm.R"], y["UpperArm.L"]) > HUMVEE_ROOF + 0.15),
			"%s: the drawn head and shoulders are above the roof" % id, str(y))
	# The same body with the lift on: the hull is under it here too, so the checks above can fail.
	man.figure.floor_reach = man.FIGURE_FLOOR_REACH
	var lifted := _drawn_heights(view, man, vehicle)
	_check(minf(lifted["Foot.R"], lifted["Foot.L"]) > HUMVEE_ROOF - 0.2, "%s: the floor lift would stand them on the roof" % id, str(lifted))
	man.set_riding(&"")
	_check(man.figure.floor_reach == man.FIGURE_FLOOR_REACH, "%s: out of the seat the lift is back" % id, str(man.figure.floor_reach))
	_drawn_heights(view, man, vehicle)


## Height of a rider's drawn bones in the vehicle's own frame, by bone name, once the pose has settled.
func _drawn_heights(view: Node, man: Object, vehicle: Object) -> Dictionary:
	for i in 40:
		man.present(1.0 / 60.0)
		view._pose_rider(MAN, man, vehicle, &"gunner")
	var sk: Skeleton3D = man.figure.skeleton()
	var into: Transform3D = vehicle.node.global_transform.affine_inverse() * sk.global_transform
	var y := {}
	for bone: String in ["Foot.R", "Foot.L", "Hips", "UpperArm.R", "UpperArm.L", "Head"]:
		y[bone] = snappedf((into * GSHumanoidIk.global_pose(sk, sk.find_bone(bone)).origin).y, 0.001)
	return y


func _gunner_hands(view: Node, man: Object, vehicle: Object, id: String) -> void:
	var row: Dictionary = {}
	for mount: Dictionary in vehicle.def.meta.mounts:
		if mount.seat == "gunner":
			row = mount
	var yaw: Node3D = vehicle.node.get_node(NodePath(str(row.yaw_path)))
	var pitch: Node3D = vehicle.node.get_node(NodePath(str(row.pitch_path)))
	var sk: Skeleton3D = man.figure.skeleton()
	var centre := deg_to_rad(float(row.get("yaw_center_deg", 0.0)))
	var worst := 0.0
	var short := -1.0
	var shortest := ""
	var facing := 0.0
	var solved := 0
	# To the mount's own limits; a full ring is the same all round.
	var side_on := minf(float(row.yaw_limit_deg), 90.0)
	for turn: float in [0.0, side_on, -side_on]:
		for tip: float in [0.0, float(row.pitch_max_deg), float(row.pitch_min_deg)]:
			yaw.rotation.y = centre + deg_to_rad(turn)
			pitch.rotation.x = deg_to_rad(tip)
			for i in 20:
				man.present(1.0 / 60.0)
				view._draw.pose_rider(MAN, man, vehicle, &"gunner")
			var grips: PackedVector3Array = view._draw.grips(MAN)
			if grips.size() == 2:
				solved += 1
				var arms: PackedInt32Array = view._draw.arms(MAN)
				for side in 2:
					var bone := sk.find_bone("Middle1.R" if side == 0 else "Middle1.L")
					var at: Vector3 = sk.global_transform * GSHumanoidIk.global_pose(sk, bone).origin
					# An arm too short for the gun points at the grip, straight out.
					var from: Vector3 = sk.global_transform * GSHumanoidIk.global_pose(sk, arms[side * 3]).origin
					var elbow: Vector3 = sk.global_transform * GSHumanoidIk.global_pose(sk, arms[side * 3 + 1]).origin
					var arm := from.distance_to(elbow) + elbow.distance_to(at)
					var needed := from.distance_to(grips[side])
					if needed - arm > short:
						short = needed - arm
						var into: Transform3D = vehicle.node.global_transform.affine_inverse()
						shortest = "yaw %d pitch %d side %d, shoulder %s, grip %s" % [turn, tip, side, into * from, into * grips[side]]
					worst = maxf(worst, at.distance_to(grips[side]) - maxf(needed - arm, 0.0))
				view._draw.forget(MAN)
			if row.yaw_path == str(vehicle.def.get_seat(&"gunner").attach_path):
				var ahead: Vector3 = yaw.global_basis.z.normalized()
				facing = maxf(facing, rad_to_deg(ahead.angle_to(man.body_mesh.global_basis.z.normalized())))
	_check(solved == 9, "%s: the gunner's arms are solved" % id, "%d of 9" % solved)
	_check(worst < 0.03, "%s: both hands stay on the grips" % id, "worst %.3f m" % worst)
	_check(short < 0.0 or id.begins_with("stand-in"), "%s: the grips are within the arms' reach" % id, "%.3f m short at %s" % [short, shortest])
	_check(facing < 2.0, "%s: a standing gunner turns with the gun" % id, "%.1f degrees off" % facing)
	_check(not man.held_may_show() and man.figure.hold == 0, "%s: with no gun of their own" % id, "hold %s" % man.figure.hold)
	yaw.rotation.y = centre
	pitch.rotation.x = 0.0


## The helicopter's open cabin: the crew of a flying one is shot through the doors over a physics trace (the one an
## imported map uses), the belly stops a shot from below, and a dead rider leaves a free seat.
func _test_helicopter() -> void:
	# On the raised middle: the box map ends at 24 m and a pad beyond it has no floor.
	var at := Vector3(0.0, 1.6, 0.0)
	veh.pads.apply([{"id": "heli", "vehicle": "heli", "pos": [at.x, at.y, at.z]}])
	await _ticks(TICK_RATE)
	var heli: Object = null
	for vehicle: Object in veh.all_vehicles():
		if vehicle.is_alive() and vehicle.def.id == &"heli":
			heli = vehicle
	if not _check(heli != null, "a helicopter spawns"):
		return
	for id: int in [PILOT, GUNNER, SHOOTER]:
		game.add_player(id, "Crew%d" % id)
	await _ticks(2)
	var pilot := game.player_for(PILOT)
	var gunner := game.player_for(GUNNER)
	_put(SHOOTER, heli.position() + Vector3(0.0, 0.0, 40.0))
	for id: int in [PILOT, GUNNER]:
		game.end_spawn_protection(id)
	_check(veh.board(pilot, heli, &"pilot") and veh.board(gunner, heli, &"gunner"), "a pilot and a door gunner board")
	var started: float = heli.position().y
	var up := GSFpsCommand.new()
	up.move = Vector2(0.0, 1.0)
	for i in TICK_RATE * 5:
		await get_tree().physics_frame
		game.tick({PILOT: [up, GSWeaponCommand.new()]})
	_check(heli.position().y > started + 4.0, "the pilot takes off", "%.1f m" % (heli.position().y - started))
	await _ticks(TICK_RATE * 3, [PILOT, GUNNER])
	var trace := GSTracePhysics.new()
	trace.bind(heli.node.get_world_3d())
	var kept: GSTrace = game.combat.trace
	game.combat.trace = trace
	var frame: Basis = heli.node.global_basis.orthonormalized()
	var whole: float = gunner.health.health
	var hull: float = heli.health
	_shoot(gunner.position + frame.y * 0.7, -frame.y, 8.0)
	_check(gunner.health.health == whole and heli.health < hull, "the belly stops a shot from below, and the craft takes it",
		"gunner %s, hull %s -> %s" % [gunner.health.health, hull, heli.health])
	await _ticks(1, [PILOT, GUNNER])
	_shoot(gunner.position + frame.y * 0.7, -frame.x, 12.0)
	_check(gunner.health.health < whole, "a shot through the door hits the gunner", "%s -> %s" % [whole, gunner.health.health])
	var flying: float = pilot.health.health
	_shoot(pilot.position + frame.y * 0.7, -frame.x, 12.0)
	_check(pilot.health.health < flying, "and one through the cockpit side hits the pilot", "%s -> %s" % [flying, pilot.health.health])
	var view: Node = load("res://game/fc_vehicle_client.gd").new()
	view.client = {"game": game, "player": null}
	add_child(view)
	view.set_process(false)
	if gunner.body_mesh == null:
		gunner.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(&"nine"))
	view._show_bodies(veh)
	_check(gunner.body_mesh.visible, "the door gunner is drawn in his seat")
	_check_chase_view(view, gunner)
	# Instant respawn is the default: a wait, so that the death can still be seen two ticks later.
	var wait: float = game.match_node.rules.respawn_delay_sec
	game.match_node.rules.respawn_delay_sec = 5.0
	for i in 20:
		if not gunner.is_alive():
			break
		await _ticks(1, [PILOT, GUNNER])
		_shoot(gunner.position + frame.y * 0.7, -frame.x, 12.0)
	await _ticks(2, [PILOT])
	_check(not gunner.is_alive() and veh.vehicle_of_player(GUNNER) == null and not heli.occupants.has(&"gunner"),
		"a dead gunner leaves the seat", "alive %s, seats %s" % [gunner.is_alive(), heli.occupants])
	game.match_node.rules.respawn_delay_sec = wait
	# What the death does to the body (the ragdoll takes its place) happens before the seat is let go of.
	gunner.body_mesh.visible = false
	view._show_bodies(veh)
	_check(not gunner.body_mesh.visible, "no corpse is left sitting in the door")
	for i in TICK_RATE * 8:
		if gunner.is_alive():
			break
		await _ticks(1, [PILOT])
	view._show_bodies(veh)
	_check(gunner.is_alive() and gunner.body_mesh.visible, "and he is drawn again once he respawns")
	view.free()
	var next := game.player_for(SHOOTER)
	_put(SHOOTER, heli.position() - heli.node.global_basis.x * 2.5)
	_check(veh.board(next, heli, &"gunner"), "and another takes it")
	game.combat.trace = kept


## The gunner as the player at this keyboard: his body follows the camera he rides with.
func _check_chase_view(view: Node, gunner: Node) -> void:
	view.client = {"game": game, "player": gunner, "_death_eyes": null}
	view._camera.mode = view._camera.FIRST
	view._show_bodies(game.vehicles)
	_check(not gunner.chase_view and not gunner.body_mesh.visible, "his own eyes do not see his body")
	view._camera.mode = view._camera.THIRD
	view._show_bodies(game.vehicles)
	_check(gunner.chase_view and gunner.body_mesh.visible, "his own chase camera does")
	# Left before a body was built: nothing but the frame's own reset takes the view back.
	var walker := game.player_for(SHOOTER)
	walker.chase_view = true
	view.client.player = walker
	view._show_bodies(game.vehicles)
	_check(not walker.chase_view, "on foot the chase view is over")
	view.client.player = null


func _shoot(target: Vector3, from_side: Vector3, distance: float) -> void:
	var shot := GSShot.make(&"test", SHOOTER, game.current_tick(), 0)
	shot.origin = target + from_side * distance
	shot.direction = -from_side
	shot.pellets = [shot.direction]
	shot.damage = 20.0
	shot.damage_type = game.combat.damage_type(FcContent.DAMAGE_BULLET)
	shot.max_range = 100.0
	game.combat.set_authoritative_origin(SHOOTER, shot.origin)
	game.combat.resolve_shot(shot)
	veh._walk.shoot(veh, [shot])

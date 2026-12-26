extends RefCounted
## A seated player's FPS and weapon commands turned into a vehicle command and mount fire, the crew
## bots' equivalent, and the walk to a vehicle. Server side; [code]fc_vehicles.gd[/code] calls it.

const COMMAND := "res://addons/gs_vehicle/core/gs_vehicle_command.gd"
const FcContent := preload("fc_content.gd")
const FcPlayer := preload("fc_player.gd")
## Stick per degree of mouse travel in a jet, and the travel above which it is a recentre, not a move.
const JET_GAIN := 0.25
## What is left of the virtual stick a tick later: a mouse only reports movement, so a pull has to be remembered or
## the elevator is centred again the tick after the hand stops, and the jet never rotates off the runway.
const JET_STICK_HOLD := 0.97
const JET_JUMP_DEG := 30.0


static func flies(vehicle: Object) -> bool:
	return vehicle.def.id == &"jet" or String(vehicle.def.category) == "air"


## The rider's pose in [param seat] (a gs-vehicle seat def).
static func seat_pose(seat: Object) -> StringName:
	return seat.meta.get("pose", &"drive" if seat.drives else (&"stand" if seat.may_fire else &"sit"))


static func seat_position(vehicle: Object, seat_id: StringName) -> Vector3:
	var seat = vehicle.def.get_seat(seat_id)
	if seat == null:
		return vehicle.node.global_position
	probe_rider()
	if rider_frame != null:
		return rider_frame.seat_position(vehicle.node, seat.attach_path, seat.seat_offset)
	var from: Node3D = vehicle.node
	if not str(seat.attach_path).is_empty():
		var found: Node = vehicle.node.get_node_or_null(seat.attach_path)
		if found is Node3D:
			from = found
	return from.global_transform * seat.seat_offset


## A world look (yaw, pitch in radians) as the hull sees it: yaw positive left, pitch positive up.
static func hull_aim(vehicle: Object, yaw: float, pitch: float) -> Vector2:
	var world := Basis.from_euler(Vector3(pitch, yaw, 0.0)) * Vector3.FORWARD
	var local: Vector3 = vehicle.node.global_basis.orthonormalized().inverse() * world
	return Vector2(atan2(-local.x, -local.z), asin(clampf(local.y, -1.0, 1.0)))


## The gs-sim class of this name, or null where the library has none: the script beside each call is the fallback.
static func native(name: StringName) -> Object:
	return ClassDB.instantiate(name) if ClassDB.class_exists(name) else null


static var rider: Object = null
## The rider when its library has the level 116 calls (still, seat_position, seated, hud, hud_gun), else null.
static var rider_frame: Object = null
static var _rider_probed := false


static func probe_rider() -> void:
	if not _rider_probed:
		_rider_probed = true
		rider = native(&"GSSimVehicleRider")
		rider_frame = rider if rider != null and rider.has_method(&"still") else null


static func ride(owner: Object, commands: Dictionary, id: int, vehicle: Object) -> void:
	var pair: Array = commands.get(id, [])
	if pair.size() < 2:
		# A dropped packet: the vehicle and the gun keep what they were last told.
		return
	var move: GSFpsCommand = pair[0]
	var fire: GSWeaponCommand = pair[1]
	var held: Dictionary = owner.seated[id]
	var seat = vehicle.def.get_seat(held.seat)
	probe_rider()
	var aim := Vector2.ZERO
	if seat != null and seat.drives:
		# One command a vehicle, every field rewritten each tick: the spawner holds it between ticks.
		var command: Object = vehicle.meta.get("ride_command")
		if command == null:
			command = load(COMMAND).new()
			vehicle.meta["ride_command"] = command
		if rider != null:
			var keys := (int(move.is_pressed(GSFpsCommand.BUTTON_JUMP)) | int(move.is_pressed(GSFpsCommand.BUTTON_CROUCH)) << 1
				| int(move.is_pressed(GSFpsCommand.BUTTON_SPRINT)) << 2)
			aim = rider.drive(command, vehicle.node.global_basis, move.yaw, move.pitch, move.move, keys)
			if flies(vehicle):
				rider.jet(command, held, move.yaw, move.pitch, JET_GAIN, JET_STICK_HOLD, JET_JUMP_DEG)
		else:
			aim = hull_aim(vehicle, deg_to_rad(move.yaw), deg_to_rad(move.pitch))
			_drive(command, held, vehicle, move, aim)
		owner.spawner.set_command(vehicle.instance_id, StringName(str(id)), command)
	elif rider != null:
		aim = rider.hull_aim(vehicle.node.global_basis, move.yaw, move.pitch)
	else:
		aim = hull_aim(vehicle, deg_to_rad(move.yaw), deg_to_rad(move.pitch))
	# The right mouse button is the player's aim (BUTTON_AIM), a bash is BUTTON_ALT: in a seat both are the alternate.
	var trigger := [fire.buttons & GSWeaponCommand.BUTTON_ATTACK != 0, fire.buttons & (GSWeaponCommand.BUTTON_ALT | FcPlayer.BUTTON_AIM) != 0]
	fire_seat(owner, vehicle, held.seat, id, aim, trigger)
	_still(commands, id, move, held)


## The script twin of GSSimVehicleRider.drive and jet.
static func _drive(command: Object, held: Dictionary, vehicle: Object, move: GSFpsCommand, aim: Vector2) -> void:
	command.throttle = clampf(move.move.y, -1.0, 1.0)
	command.steer = clampf(move.move.x, -1.0, 1.0)
	command.handbrake = move.is_pressed(GSFpsCommand.BUTTON_JUMP)
	command.brake = 1.0 if command.handbrake else 0.0
	command.set(&"stunt", move.is_pressed(GSFpsCommand.BUTTON_CROUCH))
	command.set(&"boost", move.is_pressed(GSFpsCommand.BUTTON_SPRINT))
	command.exit_requested = false
	command.aim_yaw = aim.x
	command.aim_pitch = aim.y
	command.set(&"yaw", 0.0)
	command.set(&"roll", 0.0)
	command.set(&"pitch", 0.0)
	if flies(vehicle):
		_jet(command, held, move)


## Battlefield 3 jet keys: W/S throttle, A/D rudder, the mouse rolls and pitches.
static func _jet(command: Object, held: Dictionary, move: GSFpsCommand) -> void:
	var yawed := wrapf(move.yaw - float(held.yaw), -180.0, 180.0)
	var pitched: float = move.pitch - float(held.pitch)
	held.yaw = move.yaw
	held.pitch = move.pitch
	if absf(yawed) > JET_JUMP_DEG or absf(pitched) > JET_JUMP_DEG:
		yawed = 0.0
		pitched = 0.0
	command.set(&"yaw", command.steer)
	command.steer = 0.0
	var roll := clampf(float(held.get("roll", 0.0)) * JET_STICK_HOLD - yawed * JET_GAIN, -1.0, 1.0)
	var pitch := clampf(float(held.get("stick", 0.0)) * JET_STICK_HOLD + pitched * JET_GAIN, -1.0, 1.0)
	held["roll"] = roll
	held["stick"] = pitch
	command.set(&"roll", roll)
	command.set(&"pitch", pitch)


## The seat's guns: the trigger fires its first mount, the alternate its second.
static func fire_seat(owner: Object, vehicle: Object, seat_id: StringName, id: int, aim: Vector2, trigger: Array) -> void:
	var held: Object = owner.mounts.get(vehicle.instance_id)
	if held == null:
		return
	held.set_aim(seat_id, aim.x, aim.y)
	var nth := 0
	for mount: Dictionary in vehicle.def.meta.get("mounts", []):
		if StringName(str(mount.get("seat", ""))) != seat_id:
			continue
		# The alternate fires every mount after the first: the jet has two missile racks.
		if trigger[mini(nth, trigger.size() - 1)]:
			var round_: Dictionary = held.try_fire(StringName(str(mount.get("id", ""))))
			if not round_.is_empty():
				_launch(owner, vehicle, id, round_)
		nth += 1


## A machine-gun round is a hitscan shot; a shell or a missile is a projectile that explodes.
static func _launch(owner: Object, vehicle: Object, id: int, round_: Dictionary) -> void:
	var game = owner.game
	var tick: int = game.current_tick()
	var origin: Vector3 = round_.origin
	var direction: Vector3 = round_.direction
	if str(round_.kind) == "mg":
		var shot := GSShot.make(vehicle.def.id, id, tick, 0)
		shot.origin = origin
		shot.direction = direction
		shot.pellets = [direction]
		shot.damage = float(round_.damage)
		shot.damage_type = game.combat.damage_type(FcContent.DAMAGE_BULLET)
		shot.max_range = 500.0
		game.combat.set_authoritative_origin(id, origin)
		game.combat.resolve_shot(shot)
		owner._shoot_vehicles(shot)
		return
	if game.projectiles == null:
		return
	var spawn := GSWeaponSpawn.new()
	spawn.id = vehicle.def.id
	spawn.origin = origin
	spawn.velocity = direction * maxf(float(round_.speed_mps), 30.0)
	spawn.radius = 0.15
	spawn.life_ticks = int(game.tick_rate) * 8
	spawn.damage = float(round_.damage)
	spawn.damage_type = game.combat.damage_type(FcContent.DAMAGE_BLAST)
	spawn.splash_radius = float(round_.splash_m)
	spawn.splash_damage = float(round_.damage)
	spawn.owner_entity = id
	spawn.tick = tick
	game.projectiles.launch(spawn)
	# The weapon catalogue has no def for a vehicle's shell, which is where projectiles read this.
	game.projectiles.flying().back().explodes = true


static func crew(owner: Object, commands: Dictionary, id: int, vehicle: Object) -> void:
	var pair: Array = commands.get(id, [])
	var held: Dictionary = owner.seated[id]
	var move: GSFpsCommand = pair[0] if pair.size() > 0 else GSFpsCommand.new()
	if owner.crew == null:
		_still(commands, id, move, held)
		return
	var rider := StringName(str(id))
	var drives: bool = vehicle.def.get_seat(held.seat).drives
	if not (owner.game.bot_vehicle_drive if drives else owner.game.bot_vehicle_ride):
		# The cvar went off with the bot aboard: it gets out. A vehicle too fast or too high to leave
		# is braked meanwhile, or the last command would hold its throttle down.
		owner.toggle(owner.game.player_for(id))
		if drives and owner.seated.has(id):
			var stop: Object = load(COMMAND).new()
			stop.brake = 1.0
			owner.spawner.set_command(vehicle.instance_id, rider, stop)
		_still(commands, id, move, held)
		return
	var made: Dictionary = owner.crew.think(rider, vehicle, held.seat, 1.0 / float(owner.game.tick_rate))
	if made.get("leave", false):
		owner.toggle(owner.game.player_for(id))
		return
	if made.get("command") != null:
		owner.spawner.set_command(vehicle.instance_id, rider, made.command)
	var look: Variant = made.get("aim")
	if look is Vector2:
		var aim := hull_aim(vehicle, look.x, look.y)
		fire_seat(owner, vehicle, held.seat, id, aim, [made.get("fire", false), false])
	_still(commands, id, move, held)


## The rider's own body does nothing: no walking, no jumping, no shooting its hand weapon. The command pair is
## [param held]'s own, two taken in turn (the last tick's stays whole for one tick) and rewritten every tick.
# native-twin: GSSimVehicleRider.still
static func _still(commands: Dictionary, id: int, move: GSFpsCommand, held: Dictionary) -> void:
	var pairs: Array = held.get("quiet", [])
	if pairs.is_empty():
		pairs = [[GSFpsCommand.new(), GSWeaponCommand.new()], [GSFpsCommand.new(), GSWeaponCommand.new()]]
		held["quiet"] = pairs
	var turn: int = 1 - int(held.get("turn", 0))
	held["turn"] = turn
	var out: Array = pairs[turn]
	var pair: Array = commands.get(id, [])
	quiet_into(move, out[0], pair[1] if pair.size() > 1 else null, out[1])
	commands[id] = out


static func quiet_into(move: GSFpsCommand, quiet: GSFpsCommand, held_fire: GSWeaponCommand, fire: GSWeaponCommand) -> void:
	probe_rider()
	if rider_frame != null:
		rider_frame.still(move, quiet, held_fire, fire)
		return
	quiet.move = Vector2.ZERO
	quiet.yaw = move.yaw
	quiet.pitch = move.pitch
	quiet.buttons = 0
	fire.buttons = 0
	fire.slot = held_fire.slot if held_fire != null else 0
	fire.yaw = held_fire.yaw if held_fire != null else 0.0
	fire.pitch = held_fire.pitch if held_fire != null else 0.0


static func walk(commands: Dictionary, id: int, from: Vector3, to: Vector3) -> void:
	var pair: Array = commands.get(id, [])
	if pair.size() < 2:
		return
	var move: GSFpsCommand = pair[0].duplicate_command()
	move.yaw = rad_to_deg(atan2(from.x - to.x, from.z - to.z))
	move.pitch = 0.0
	move.move = Vector2(0.0, 1.0)
	commands[id] = [move, pair[1]]

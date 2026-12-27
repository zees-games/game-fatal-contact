extends RefCounted
## What a crew bot does in its seat, what a seat's round becomes, and the walk to a vehicle. The riders' own
## commands are gs-sim's (GSSimVehicleMatch). Server side; [code]fc_vehicles.gd[/code] calls it.

const COMMAND := "res://addons/gs_vehicle/core/gs_vehicle_command.gd"
const FcContent := preload("fc_content.gd")


static func flies(vehicle: Object) -> bool:
	return vehicle.def.id == &"jet" or String(vehicle.def.category) == "air"


## The rider's pose in [param seat] (a gs-vehicle seat def).
static func seat_pose(seat: Object) -> StringName:
	return seat.meta.get("pose", &"drive" if seat.drives else (&"stand" if seat.may_fire else &"sit"))


# native-twin: GSSimVehicleRider.seat_position
static func seat_position(vehicle: Object, seat_id: StringName) -> Vector3:
	var seat = vehicle.def.get_seat(seat_id)
	probe_rider()
	if seat == null or rider_frame == null:
		return vehicle.node.global_position
	return rider_frame.seat_position(vehicle.node, seat.attach_path, seat.seat_offset)


## The gs-sim class of this name, or null where the library has none.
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


## A machine-gun round is a hitscan shot; a shell or a missile is a projectile that explodes.
static func _launch(vehicle: Object, id: int, round_: Dictionary, owner: Object) -> void:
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
		owner._shoot_vehicles([shot])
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


## The crew's mind for a riding bot. Adds its row for GSSimVehicleMatch.crew to [param rows]: `[id, seat, vehicle,
## look, fire]`, with no look for a gun left alone. A bot that got out has none, or only a body to still.
# hot-script: rules what a bot aboard is told (gs-vehicle's crew decides it)
static func crew(owner: Object, id: int, rows: Array[Array]) -> void:
	var vehicle: Object = owner.vehicle_of_player(id)
	if vehicle == null:
		return
	var held: Dictionary = owner.seated[id]
	if owner.crew == null:
		rows.append([id, held, vehicle, null, false])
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
		rows.append([id, held, vehicle, null, false])
		return
	var made: Dictionary = owner.crew.think(rider, vehicle, held.seat, 1.0 / float(owner.game.tick_rate))
	if made.get("leave", false):
		owner.toggle(owner.game.player_for(id))
		return
	if made.get("command") != null:
		owner.spawner.set_command(vehicle.instance_id, rider, made.command)
	var look: Variant = made.get("aim")
	rows.append([id, held, vehicle, look if look is Vector2 else null, made.get("fire", false)])


## The rider's own body does nothing: no walking, no jumping, no shooting its hand weapon. The command pair is
## [param held]'s own, two taken in turn (the last tick's stays whole for one tick) and rewritten every tick.
# native-twin: GSSimVehicleRider.still
static func walk(commands: Dictionary, id: int, from: Vector3, to: Vector3) -> void:
	var pair: Array = commands.get(id, [])
	if pair.size() < 2:
		return
	var move: GSFpsCommand = pair[0].duplicate_command()
	move.yaw = rad_to_deg(atan2(from.x - to.x, from.z - to.z))
	move.pitch = 0.0
	move.move = Vector2(0.0, 1.0)
	commands[id] = [move, pair[1]]

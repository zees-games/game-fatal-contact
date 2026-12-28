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
	# The weapon catalogue has no def for a vehicle's shell, which is where projectiles read this.
	spawn.meta[&"explodes"] = true
	game.projectiles.launch(spawn)

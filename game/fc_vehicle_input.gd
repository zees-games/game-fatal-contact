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



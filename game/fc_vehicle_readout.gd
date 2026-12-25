extends RefCounted
## What [code]fc_vehicle_client.gd[/code] draws that only changes on an event: a vehicle coming into
## the world, or somebody taking or leaving a seat. Kept apart so the per-frame node allocates and
## names nothing; it writes the moving numbers into the dictionary made here.

const Input_ := preload("fc_vehicle_input.gd")


## Sound and texture tier for a vehicle first seen: {audio, guns, driver_seat, boom, horn}.
static func adopt(client: Object, vehicle: Object, audio_script: GDScript, textures: GDScript) -> Dictionary:
	var audio: Node3D = audio_script.new()
	vehicle.node.add_child(audio)
	audio.setup(vehicle.def)
	var settings: Object = client.presentation.settings if client.presentation != null else null
	textures.follow(vehicle.node, vehicle.def, settings)
	var guns: Array[StringName] = []
	for mount: Dictionary in vehicle.def.meta.get("mounts", []):
		guns.append(StringName(str(mount.get("id", ""))))
	var driver_seat: StringName = &""
	for seat in vehicle.def.seats:
		if seat.drives:
			driver_seat = seat.id
			break
	return {"audio": audio, "guns": guns, "driver_seat": driver_seat, "boom": audio.stream_of("explosion") if audio.has_method(&"stream_of") else null,
			"horn": vehicle.meta.get("horn", 0)}


## The HUD state of one seat, without what moves. [code]gun[/code] is the seat's first mount, empty
## for a seat with none; [code]gun_count[/code] says whether alt fire is a second gun or the zoom.
static func seat_state(game: Object, vehicle: Object, seat_id: StringName) -> Dictionary:
	var seats: Array = []
	for seat in vehicle.def.seats:
		var rider := str(vehicle.occupants.get(seat.id, ""))
		var who = game.player_for(rider.to_int()) if not rider.is_empty() else null
		var shown := str(who.display_name) if who != null and &"display_name" in who else rider
		seats.append({"name": String(seat.id).capitalize(), "rider": shown, "mine": seat.id == seat_id})
	var state := {"name": vehicle.def.name_or_id(), "seats": seats, "flies": Input_.flies(vehicle),
			"gun": &"", "gun_count": 0}
	for mount: Dictionary in vehicle.def.meta.get("mounts", []):
		if StringName(str(mount.get("seat", ""))) != seat_id:
			continue
		if state.gun_count == 0:
			state.gun = StringName(str(mount.get("id", "")))
			state.kind = str(mount.get("kind", "mg"))
			state.magazine = int(mount.get("magazine", 0))
		state.gun_count += 1
	return state

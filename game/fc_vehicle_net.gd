extends GSNetBehaviour
## One vehicle pad's vehicle on the wire: the chassis (gs-vehicle's sync specs), its mounts and who
## sits where. One per pad for the whole map, so a snapshot's entities never come and go with a wreck.
## Server authoritative and interpolated; a client's copy is posed by [code]fc_net_vehicles.gd[/code].

const SYNC := "res://addons/gs_vehicle/net/gs_vehicle_net_sync.gd"
## The sync specs' three position floats, sent as one grid position (as a player's): 51 bits and
## one property index for 96 bits and three.
const AXES: Array[StringName] = [&"net_x", &"net_y", &"net_z"]

## The server's pads node and this entity's pad.
var pads: Node = null
var pad_id := ""
## The FcVehicles whose mounts are read (server).
var owner_node: Node = null
## The instance (the client's mirror; the server's template for the mounts' declarations).
var vehicle: RefCounted = null
var mounts: RefCounted = null
## Called after a client's state changed.
var drawn := Callable()
var values: Dictionary = {}
## Client: who [code]_draw[/code] last seated, per seat of the def.
var seen := PackedInt64Array()
## `net_rider_<seat>`, made once.
var riders: Array[StringName] = []
## Server: the vehicle last sent.
var _last: Object = null
var _sync: GDScript = null
## Reads the vehicle and its riders into [member values]; null where the library has none.
var _wire: Object = ClassDB.instantiate(&"GSSimVehicleWire") if ClassDB.class_exists(&"GSSimVehicleWire") else null


func _get(property: StringName) -> Variant:
	var axis := AXES.find(property)
	if axis >= 0:
		return (values[&"net_position"] as Vector3)[axis]
	return values.get(property)


# hot-script: hook the native tick does this itself; the script is for an override or a direct call. Per-tick work here: WRITE IT IN RUST.
func _set(property: StringName, value: Variant) -> bool:
	var axis := AXES.find(property)
	if axis >= 0:
		var at: Vector3 = values[&"net_position"]
		at[axis] = float(value)
		values[&"net_position"] = at
		return true
	if not values.has(property):
		return false
	values[property] = value
	return true
var _sync_type: Script = preload(SYNC)

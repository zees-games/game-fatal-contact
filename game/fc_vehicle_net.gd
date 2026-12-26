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
## gs-sim's twin of the pull below; null where the library has none.
var _wire: Object = ClassDB.instantiate(&"GSSimVehicleWire") if ClassDB.class_exists(&"GSSimVehicleWire") else null


func _get(property: StringName) -> Variant:
	var axis := AXES.find(property)
	if axis >= 0:
		return (values[&"net_position"] as Vector3)[axis]
	return values.get(property)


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


func _register_net_vars() -> void:
	_declare({"property": &"net_present", "type": "BOOL", "bits": 0, "interpolated": false})
	_sync = load(SYNC)
	_declare({"property": &"net_position", "type": "VECTOR3_POSITION", "bits": 0, "interpolated": true})
	for spec: Dictionary in _sync.specs():
		if not AXES.has(spec.property):
			_declare(spec)
	if mounts != null:
		for spec: Dictionary in mounts.specs():
			_declare(spec)
	for i in vehicle.def.seats.size():
		riders.append(StringName("net_rider_%d" % i))
		_declare({"property": riders[i], "type": "UINT", "bits": 32, "interpolated": false})
	seen.resize(riders.size())
	_declare({"property": &"net_horn", "type": "UINT", "bits": 8, "interpolated": false})


func _declare(spec: Dictionary) -> void:
	var property: StringName = spec.property
	match str(spec.type):
		"BOOL":
			values[property] = false
		"FLOAT":
			values[property] = 0.0
		"VECTOR3_POSITION":
			values[property] = Vector3.ZERO
		"QUATERNION":
			values[property] = Quaternion.IDENTITY
		_:
			values[property] = 0
	var declared := replicate(property, GSNetVar.Type[spec.type])
	if int(spec.bits) > 0:
		declared.bits(int(spec.bits))
	if spec.interpolated:
		declared.interpolated()


func pull() -> void:
	var live: Object = pads.vehicle_of(pad_id) if pads != null and is_instance_valid(pads) else null
	var present: bool = live != null and live.is_alive() and live.node.is_inside_tree()
	values[&"net_present"] = present
	if not present:
		# Only a wreck says 0: clients blow that one up, not one its pad took back.
		if _last != null and _last.health <= 0.0:
			values[&"net_health"] = 0
		_last = null
		return
	_last = live
	var held: RefCounted = owner_node.mounts.get(live.instance_id)
	if held != null:
		held.pull(self)
	if _wire != null:
		_wire.pull(live, values, riders)
		return
	_sync.pull(live, self)
	var seats: Array = live.def.seats
	for i in seats.size():
		values[riders[i]] = String(live.occupants.get(seats[i].id, &"0")).to_int()
	values[&"net_horn"] = live.meta.get("horn", 0)


func _net_simulate(_tick: int, _delta: float) -> void:
	if identity != null and identity.is_authoritative:
		pull()


func _net_state_applied(_tick: int) -> void:
	if drawn.is_valid():
		drawn.call(self)


func _net_interpolated(_tick: int) -> void:
	if drawn.is_valid():
		drawn.call(self)

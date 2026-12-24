extends GSNetBehaviour
## One vehicle pad's vehicle on the wire: the chassis (gs-vehicle's sync specs), its mounts and who
## sits where. One per pad for the whole map, so a snapshot's entities never come and go with a wreck.
## Server authoritative and interpolated; a client's copy is posed by [code]fc_net_vehicles.gd[/code].

const SYNC := "res://addons/gs_vehicle/net/gs_vehicle_net_sync.gd"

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


func _get(property: StringName) -> Variant:
	return values.get(property)


func _set(property: StringName, value: Variant) -> bool:
	if not values.has(property):
		return false
	values[property] = value
	return true


func _register_net_vars() -> void:
	_declare({"property": &"net_present", "type": "BOOL", "bits": 0, "interpolated": false})
	for spec: Dictionary in load(SYNC).specs():
		_declare(spec)
	if mounts != null:
		for spec: Dictionary in mounts.specs():
			_declare(spec)
	for i in vehicle.def.seats.size():
		_declare({"property": StringName("net_rider_%d" % i), "type": "UINT", "bits": 32, "interpolated": false})


func _declare(spec: Dictionary) -> void:
	var property: StringName = spec.property
	match str(spec.type):
		"BOOL":
			values[property] = false
		"FLOAT":
			values[property] = 0.0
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
		return
	load(SYNC).pull(live, self)
	var held: RefCounted = owner_node.mounts.get(live.instance_id)
	if held != null:
		held.pull(self)
	var seats: Array = live.def.seats
	for i in seats.size():
		values[StringName("net_rider_%d" % i)] = String(live.occupants.get(seats[i].id, &"0")).to_int()


func _net_simulate(_tick: int, _delta: float) -> void:
	if identity != null and identity.is_authoritative:
		pull()


func _net_state_applied(_tick: int) -> void:
	if drawn.is_valid():
		drawn.call(self)


func _net_interpolated(_tick: int) -> void:
	if drawn.is_valid():
		drawn.call(self)

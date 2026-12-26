extends RefCounted
## The bridge's vehicle half: on the server one [code]fc_vehicle_net.gd[/code] entity per pad and the
## VEHICLES event naming them; on a client the mirrors they pose. Made only once `fc_vehicles` has
## been on, so a game without vehicles carries none of it.

const Behaviour := preload("fc_vehicle_net.gd")
const FcKnifeEvents := preload("fc_knife_events.gd")
const FcEvents := preload("fc_events.gd")

const ROOT := "res://addons/gs_vehicle/"

## The FcNetBridge, untyped so this file does not preload the scripts that preload it.
var bridge = null
var _holder: Node3D = null
var _entities: Array = []
## What the entities were last made for.
var _on := false
var _pads_id := 0
var _map_id: StringName = &""
var _revision: Variant = -1
var _sync: GDScript = null
## gs-sim's twin of _draw and _seat's check; null where the library has none.
var _wire: Object = ClassDB.instantiate(&"GSSimVehicleWire") if ClassDB.class_exists(&"GSSimVehicleWire") else null
var _body := PackedByteArray()


## Server, every tick: new entities when the vehicles, their pads or the map changed.
func watch() -> void:
	var game = bridge.game
	var on: bool = game.vehicles_on and game.vehicles != null and game.vehicles.pads != null
	var map_id: StringName = game.map.id if game.map != null else &""
	# `revision` moves when the running match's pads are edited (gs-vehicle 12; null before).
	var pads_id: int = game.vehicles.pads.get_instance_id() if on else 0
	var revision: Variant = game.vehicles.pads.get(&"revision") if on else null
	if on == _on and pads_id == _pads_id and map_id == _map_id and revision == _revision:
		return
	_on = on
	_pads_id = pads_id
	_map_id = map_id
	_revision = revision
	release()
	var listed: Array = []
	if on:
		for pad: Dictionary in mirrored(game.vehicles.pads):
			var def: Object = game.vehicles.catalogue.get_vehicle(StringName(str(pad.get("vehicle", ""))))
			if def == null:
				continue
			var made := _entity(def, null, 0)
			if made != null:
				made.pads = game.vehicles.pads
				made.pad_id = str(pad.get("id", ""))
				made.owner_node = game.vehicles
				listed.append([made.identity.net_id, def.id, def.seats.size(),
					made.mounts.ids().size() if made.mounts != null else 0])
	var w := GSNetWriter.new()
	w.write_varint(FcKnifeEvents.More.VEHICLES)
	w.write_string(String(map_id))
	w.write_varint(listed.size())
	for row: Array in listed:
		w.write_varint(row[0])
		w.write_string(String(row[1]))
	# After the rows, so a build that predates it stops before them: each row's wire layout, which
	# is all a client without the definition needs to step over that vehicle.
	for row: Array in listed:
		w.write_varint(row[2])
		w.write_varint(row[3])
	_body = w.to_bytes()
	bridge._send_event(0, FcEvents.Kind.MORE, _body)


## The rows that get an entity: the pads, and the vehicles somebody was in when their pad was
## edited, which are on no pad and still driven (gs-vehicle 18; none before).
# hot-script: runs when the pads change, never per tick
static func mirrored(pads: Node) -> Array:
	var rows: Array = pads.pads()
	if pads.has_method(&"strays"):
		rows.append_array(pads.strays())
	return rows


func signon(peer_id: int) -> void:
	if not _body.is_empty():
		bridge._send_event(peer_id, FcEvents.Kind.MORE, _body)


## Client, on VEHICLES: a mirror for every id at once, since gs-net stops reading a snapshot at the
## first entity it does not know.
func apply(reader: GSNetReader) -> void:
	var game = bridge.game
	var _map_id := reader.read_string()
	var count := reader.read_varint()
	if not reader.ok():
		return
	release()
	if (count > 0) != game.vehicles_on:
		game.vehicles_on = count > 0
		game.sync_vehicles()
	if count == 0:
		return
	if game.vehicles == null or not ResourceLoader.exists(ROOT + "core/gs_vehicle_providers.gd"):
		GSLog.error("vehicle", "the server has vehicles and this build cannot show them", {"count": count})
		return
	if game.vehicles.catalogue == null:
		game.vehicles.catalogue = load(ROOT + "core/gs_vehicle_providers.gd").catalogue()
	var rows: Array = []
	for i in count:
		rows.append([reader.read_varint(), StringName(reader.read_string())])
	for row: Array in rows:
		row.append(reader.read_varint())
		row.append(reader.read_varint())
	var sized := reader.ok()
	for row: Array in rows:
		var def: Object = game.vehicles.catalogue.get_vehicle(row[1])
		if def != null:
			var _made := _entity(def, _mirror_node(def), row[0])
			continue
		GSLog.error("vehicle", "the server has a vehicle this build does not", {"id": row[1]})
		if sized:
			var _held := _entity(stand_in(row[1], row[2], row[3]), null, row[0])


## A definition with nothing but the wire layout of the server's: an entity that is read and never
## drawn, because gs-net stops reading a snapshot at an id it has nothing registered for.
static func stand_in(id: StringName, seats: int, mounts: int) -> Object:
	var def: Object = load(ROOT + "core/gs_vehicle_def.gd").new()
	def.id = id
	for i in seats:
		var seat: Object = load(ROOT + "core/gs_vehicle_seat.gd").new()
		seat.id = StringName("seat%d" % i)
		def.seats.append(seat)
	var listed: Array = []
	for i in mounts:
		listed.append({"id": "mount%d" % i})
	def.meta = {"mounts": listed}
	return def


func _mirror_node(def: Object) -> Node3D:
	var node: Node3D = null
	if ResourceLoader.exists(def.scene_path):
		node = load(def.scene_path).instantiate()
	if node == null:
		node = Node3D.new()
	if node is RigidBody3D:
		node.freeze = true
	node.visible = false
	return node


## A behaviour and identity registered under [param net_id] (0 allocates: the server). The
## behaviour goes in before the identity, which collects behaviours in its `_ready`.
func _entity(def: Object, node: Node3D, net_id: int) -> Behaviour:
	var net = bridge.net
	if _holder == null:
		_holder = Node3D.new()
		_holder.name = "VehicleNet"
		bridge.add_child(_holder)
	var at := Node3D.new()
	at.name = "Vehicle%d" % _entities.size()
	_holder.add_child(at)
	var instance: RefCounted = load(ROOT + "core/gs_vehicle_instance.gd").new()
	instance.def = def
	instance.node = node
	instance.health = def.max_health
	if node != null:
		at.add_child(node)
		instance.instance_id = node.get_instance_id()
	var behaviour := Behaviour.new()
	behaviour.name = "Net"
	behaviour.vehicle = instance
	if ResourceLoader.exists(ROOT + "runtime/gs_vehicle_mounts.gd"):
		behaviour.mounts = load(ROOT + "runtime/gs_vehicle_mounts.gd").new()
		behaviour.mounts.setup(instance)
	if node != null:
		behaviour.drawn = _draw
	at.add_child(behaviour)
	var identity := GSNetIdentity.new()
	identity.name = "Identity"
	identity.owner_peer_id = 0
	identity.authority = GSNetIdentity.Authority.SERVER
	at.add_child(identity)
	var registered = net.registry.register(identity, net_id, net.clock.tick, net.config)
	if not registered.ok:
		GSLog.warn("vehicle", "could not replicate a vehicle", {"error": str(registered.error)})
		_holder.remove_child(at)
		at.queue_free()
		return null
	_entities.append(behaviour)
	if node != null:
		bridge.game.vehicles.mirrors[instance.instance_id] = instance
		if behaviour.mounts != null:
			bridge.game.vehicles.mounts[instance.instance_id] = behaviour.mounts
	return behaviour


## Client: the mirror posed from what arrived, and the seats filled from the riders.
func _draw(from: Behaviour) -> void:
	var values: Dictionary = from.values
	var vehicle: RefCounted = from.vehicle
	var vehicles = bridge.game.vehicles
	if vehicles == null or vehicle.node == null:
		return
	if vehicle.alive and not values.get(&"net_present", false):
		vehicle.meta["wrecked"] = int(values.get(&"net_health", 0)) == 0
	if _wire != null:
		_seat(from, vehicles, _wire.draw(vehicle, values))
		if vehicle.alive and from.mounts != null:
			from.mounts.apply(from)
		return
	var present: bool = values.get(&"net_present", false)
	vehicle.node.visible = present
	vehicle.alive = present
	_seat(from, vehicles, present)
	if not present:
		return
	if _sync == null:
		_sync = load(ROOT + "net/gs_vehicle_net_sync.gd")
	_sync.apply(vehicle.node, from)
	vehicle.health = float(values[&"net_health"]) / 100.0 * vehicle.def.max_health
	vehicle.meta["speed"] = float(values[&"net_speed"]) / 3.6
	vehicle.meta["horn"] = values.get(&"net_horn", 0)
	if from.mounts != null:
		from.mounts.apply(from)


## The script twin of GSSimVehicleWire.stale.
func _stale(from: Behaviour, vehicles: Node, present: bool) -> bool:
	var vehicle: RefCounted = from.vehicle
	var seats: Array = vehicle.def.seats
	for i in from.riders.size():
		var rider: int = from.values.get(from.riders[i], 0) if present else 0
		if rider != from.seen[i]:
			return true
		if rider != 0:
			var held: Variant = vehicles.seated.get(rider)
			if held == null or held.vehicle != vehicle.instance_id or held.seat != seats[i].id:
				return true
	return false


## The seats refilled only when a rider changed, or somebody else's draw took one of them.
func _seat(from: Behaviour, vehicles: Node, present: bool) -> void:
	var vehicle: RefCounted = from.vehicle
	var seats: Array = vehicle.def.seats
	if _wire != null:
		if not _wire.stale(vehicle.instance_id, seats, from.riders, from.seen, from.values, vehicles.seated, present):
			return
	elif not _stale(from, vehicles, present):
		return
	for id: int in vehicles.seated.keys():
		if vehicles.seated[id].vehicle == vehicle.instance_id:
			vehicles.seated.erase(id)
	vehicle.occupants.clear()
	for i in from.riders.size():
		var rider: int = from.values.get(from.riders[i], 0) if present else 0
		from.seen[i] = rider
		if rider == 0:
			continue
		vehicle.occupants[seats[i].id] = StringName(str(rider))
		vehicles.seated[rider] = {"vehicle": vehicle.instance_id, "seat": seats[i].id, "yaw": 0.0, "pitch": 0.0,
			"closed": vehicles.closed_of(vehicle.def)}


## Every entity out of the registry and the tree at once: a map change or the cvar going off.
func release() -> void:
	var vehicles = bridge.game.vehicles
	for behaviour: Behaviour in _entities:
		if behaviour.identity != null and bridge.net.registry.has(behaviour.identity.net_id):
			bridge.net.registry.unregister(behaviour.identity.net_id)
		if vehicles != null and vehicles.mirrors.erase(behaviour.vehicle.instance_id):
			vehicles.mounts.erase(behaviour.vehicle.instance_id)
			vehicles.seated.clear()
	_entities.clear()
	if _holder != null and is_instance_valid(_holder):
		bridge.remove_child(_holder)
		_holder.queue_free()
	_holder = null

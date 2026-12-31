extends GSSimVehicleTransport
## The bridge's vehicle half: on the server one [code]fc_vehicle_net.gd[/code] entity per pad and the
## VEHICLES event naming them; on a client the mirrors they pose. Made only once `fc_vehicles` has
## been on, so a game without vehicles carries none of it.

const Behaviour := preload("fc_vehicle_net.gd")
const FcKnifeEvents := preload("fc_knife_events.gd")
const FcEvents := preload("fc_events.gd")

const ROOT := "res://addons/gs_vehicle/"
var _vehicle_log: Script = GSLog

## The FcNetBridge, untyped so this file does not preload the scripts that preload it.
var bridge = null
var _holder: Node3D = null
var _entities: Array = []
## What the entities were last made for.
var _on := false
var _pads_id := 0
var _map_id: StringName = &""
var _revision: Variant = -1
## gs-sim's twin of _draw and _seat's check; null where the library has none.
var _wire: Object = ClassDB.instantiate(&"GSSimVehicleWire") if ClassDB.class_exists(&"GSSimVehicleWire") else null
var _body := PackedByteArray()


## The rows that get an entity: the pads, and the vehicles somebody was in when their pad was
## edited, which are on no pad and still driven (gs-vehicle 18; none before).
# hot-script: runs when the pads change, never per tick
static func mirrored(pads: Node) -> Array:
	var rows: Array = pads.pads()
	if pads.has_method(&"strays"):
		rows.append_array(pads.strays())
	return rows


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
# native-twin: GSSimVehicleWire.mirror
func _draw(from: Behaviour) -> void:
	if _wire != null:
		_wire.mirror(from, self)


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

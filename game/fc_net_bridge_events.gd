extends "fc_net_knives.gd"

const FcEvent := preload("fc_event.gd")
const FcNetLink := preload("fc_net_link.gd")
const FcSideLoops := preload("fc_side_loops.gd")
## Peers that have said they can receive. Server side.
var _ready_peers: Dictionary = {}
## Who gets fewer snapshots, and their events later, because nothing is heard from them. Server side.
var quiet_peers: Object = FcSideLoops.make_native(&"GSSimFcQuietPeers", &"lets")
var _watched_projectiles: RefCounted = null
## One input packet of one player, and what waited to hear from that peer (GSSimFcReceive).
static var _receive_native: Object = _make_receive_native()
## The RPC surface, on both ends. Created by [method attach].
var link: FcNetLink = null

## The bridge's event sending and the projectile watch that feeds it (launches and grenade effects). Split out of fc_net_bridge_players.gd for file size.


func send_event(peer_id: int, kind: int, body: PackedByteArray) -> void:
	if net == null or not net.is_server or link == null:
		return

	var payload := encode_event(kind, body)

	if payload.is_empty():
		return

	if peer_id != 0:
		if _ready_peers.has(peer_id):
			_event_to(peer_id, payload)
		return

	for ready_peer in _ready_peers:
		_event_to(int(ready_peer), payload)


func _event_to(peer_id: int, payload: PackedByteArray) -> void:
	if quiet_peers == null or not quiet_peers.keeps(peer_id, payload):
		link.send_event(peer_id, payload)


## Something came from [param peer_id]: what waited for it goes out.
# native-twin: GSSimFcReceive.heard
func _heard(peer_id: int) -> void:
	_receive_native.heard(self, peer_id)


static func _make_receive_native() -> Object:
	var native := FcSideLoops.make_native(&"GSSimFcReceive", &"take")
	if native != null:
		var command := preload("fc_net_command.gd")
		native.setup(func() -> GSNetInput: return command.new(), GSNetInput, GSNetReader, GSResult)
	return native


## Whether a snapshot of [param bytes] goes to [param peer_id] now.
func _snapshot_goes(peer_id: int, bytes: int) -> bool:
	if quiet_peers == null:
		return true
	var now := Time.get_ticks_usec()
	if not quiet_peers.lets(peer_id, net.clock.tick, now, bytes):
		return false
	for waited in quiet_peers.due(peer_id, now):
		link.send_event(peer_id, waited)
	return true


## An event as the bytes [method receive_event] reads, or empty if it would not encode.
## Public so a harness without a link delivers exactly what the link would carry.
func encode_event(kind: int, body: PackedByteArray) -> PackedByteArray:
	var writer := GSNetWriter.new()
	var wrote := net.messages.encode(FcEvent.new(kind, body), writer)

	if not wrote.ok:
		GSLog.warn(CHANNEL, "could not encode an event", {
			"kind": FcEvents.kind_name(kind), "error": str(wrote.error)
		})
		return PackedByteArray()

	return writer.to_bytes()


func _watch_projectiles() -> void:
	if net == null or not net.is_server or game == null:
		return

	if not game.grenade_effect.is_connected(_on_grenade_effect):
		game.grenade_effect.connect(_on_grenade_effect)

	var layer: RefCounted = game.projectiles

	if layer == _watched_projectiles:
		return

	_watched_projectiles = layer

	if layer != null and not layer.launched.is_connected(_on_launched):
		layer.launched.connect(_on_launched)
		layer.gadgets.said.connect(func(body: PackedByteArray) -> void: send_event(0, FcEvents.Kind.MORE, body))


func _on_grenade_effect(info: Dictionary) -> void:
	send_event(0, FcEvents.Kind.GRENADE_FX, FcEvents.write_grenade_fx(
		int(info["fx"]), info["position"], float(info["radius"]), float(info["seconds"]), int(info["victim"]), float(info.get("strength", 1.0))))


func _on_launched(spawn: GSWeaponSpawn) -> void:
	send_event(0, FcEvents.Kind.LAUNCH, FcEvents.write_launch(
		spawn, FcContent.weapon_index(spawn.id)
	))

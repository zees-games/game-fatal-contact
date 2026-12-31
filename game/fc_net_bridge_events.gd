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
## What goes to the clients: events, and gs-net's own packets as its [code]send_fn[/code] (GSSimFcSend).
static var _send_native: Object = FcSideLoops.make_native(&"GSSimFcSend", &"packet")
## The RPC surface, on both ends. Created by [method attach].
var link: FcNetLink = null

## The bridge's event sending and the projectile watch that feeds it (launches and grenade effects). Split out of fc_net_bridge_players.gd for file size.


## An event to [param peer_id] once it said READY, or to everybody who has for 0. Server side.
# native-twin: GSSimFcSend.event
func send_event(peer_id: int, kind: int, body: PackedByteArray) -> void:
	_send_native.event(self, peer_id, kind, body)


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


## An event as the bytes [method receive_event] reads, or empty if it would not encode.
## Public so a harness without a link delivers exactly what the link would carry.
# native-twin: GSSimFcSend.encode
func encode_event(kind: int, body: PackedByteArray) -> PackedByteArray:
	return _send_native.encode(self, kind, body)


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

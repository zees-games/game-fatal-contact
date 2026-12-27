extends RefCounted
## The weather, wind and disasters on the wire, held by `fc_net_knives.gd` as `fc_net_vehicles.gd` is.
##
## Weather goes out when it changes and to each player who joins; it carries its age, so a late joiner is in the same
## gust under the same snow. A disaster message is the addon's own dictionary.

const FcEvents := preload("fc_events.gd")
const FcKnifeEvents := preload("fc_knife_events.gd")
const DISASTER_BYTES := 4096

var bridge = null

var _hooked := false


## Server side, once a tick: hooks the air the first time there is one.
func watch() -> void:
	if _hooked or bridge.game == null or bridge.game.air == null:
		return
	_hooked = true
	bridge.game.air.changed.connect(func() -> void: _tell(0))
	bridge.game.air.disaster_said.connect(func(msg: Dictionary) -> void: _tell_disaster(0, msg))
	_tell(0)


func signon(peer_id: int) -> void:
	if bridge.game == null or bridge.game.air == null:
		return
	_tell(peer_id)
	if bridge.game.air.disasters != null:
		bridge.game.air.disasters.manager.send_snapshot(func(msg: Dictionary) -> void: _tell_disaster(peer_id, msg))


func _tell(peer_id: int) -> void:
	var w := GSNetWriter.new()
	w.write_varint(FcKnifeEvents.More.WEATHER)
	bridge.game.air.write(w)
	bridge._send_event(peer_id, FcEvents.Kind.MORE, w.to_bytes())


func _tell_disaster(peer_id: int, msg: Dictionary) -> void:
	var w := GSNetWriter.new()
	w.write_varint(FcKnifeEvents.More.DISASTER)
	w.write_bytes(var_to_bytes(msg))
	bridge._send_event(peer_id, FcEvents.Kind.MORE, w.to_bytes())


## Client side.
func apply_weather(reader: GSNetReader) -> void:
	var air: Node = bridge.game.start_air(false)
	if air != null:
		air.adopt(reader)


func apply_disaster(reader: GSNetReader) -> void:
	var msg: Variant = bytes_to_var(reader.read_bytes(DISASTER_BYTES))
	var air: Node = bridge.game.start_air(false)
	if msg is Dictionary and air != null and air.need_disasters():
		air.disasters.manager.receive(msg)

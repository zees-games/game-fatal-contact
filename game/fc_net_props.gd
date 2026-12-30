extends RefCounted
## The network side of a map's physics props: what happened and a joiner's state go reliably as the MAP_PROPS sub-kind of
## MORE, the props that moved go unreliably on their own call. A field has an epoch, because a client changes map on its own
## time: it keeps what was said about a map it has not built yet, and drops moves of a field it has no state for.

const FcKnifeEvents := preload("fc_knife_events.gd")
const FcEvent := preload("fc_event.gd")
const FcEvents := preload("fc_events.gd")
const FcMapLayer := preload("fc_map_layer.gd")
const CHANNEL := "arena.map_props"

enum Op { NEWS, STATE }

## News sent before everybody is given the whole state again, so a client keeps a short list.
const NEWS_MAX := 64

var bridge: Object = null
var _field: GSPropPhysField = null
var _epoch := 0
var _news := 0
var _wait := 0
## Client: what was said since the last whole state, and the field it was given to.
var _told: Array[PackedByteArray] = []
var _told_map := ""
var _told_epoch := -1


func _init(p_bridge: Object) -> void:
	bridge = p_bridge


func _props_now() -> Node:
	var game: Variant = bridge.get(&"game")
	return game.map_props if game != null and is_instance_valid(game.map_props) else null


## Either end, once: the game's props now and after every map change.
func attach(game: Node) -> void:
	var _on: int = game.map_props_built.connect(_on_built)
	if game.map_props != null:
		_on_built()


func _on_built() -> void:
	if not bridge.net.is_server:
		_catch_up()
		return
	var props: Node = _props_now()
	_epoch = (_epoch + 1) % 256
	_field = props.field if props != null else null
	if _field == null:  # the map editor made the last of them static
		_state(0)
		return
	_field.send = _send
	props.after_step = _stepped
	var _on: int = props.was_reset.connect(_state.bind(0))
	_state(0)


# hot-script: hook of the network into the props' step: the send rate, then one native pack
## Server, after each step.
func _stepped() -> void:
	_wait -= 1
	if _wait <= 0:
		var rate: int = maxi(1, int(bridge.net.config.snapshot_rate))
		_wait = maxi(1, roundi(float(bridge.game.tick_rate) / rate))
		_field.publish()


## Server: a peer that joins.
func add_peer(peer: int) -> void:
	if _field != null and is_instance_valid(_field):
		_state(peer)


func _refresh() -> void:
	if _field != null and is_instance_valid(_field):
		_state(0)


# hot-script: rules an event: a peer joins, the map changes, the props reset, or every NEWS_MAX news
func _state(peer: int) -> void:
	if peer == 0:
		_news = 0
	_tell(peer, Op.STATE, _field.snapshot() if _field != null else PackedByteArray())


# hot-script: rules an event: a joiner's state, or a send in which something happened to a prop; moves skip this
func _tell(peer: int, op: int, bytes: PackedByteArray) -> void:
	var w := GSNetWriter.new()
	w.write_varint(FcKnifeEvents.More.MAP_PROPS)
	w.write_varint(op)
	w.write_varint(_epoch)
	w.write_string(String(bridge.game.map.id))
	w.write_varint(bytes.size())
	w.write_bytes(bytes)
	var body := w.to_bytes()
	if body.size() > FcEvent.MAX_BODY:
		GSLog.error(CHANNEL, "physics props too large for one event, dropped", {"bytes": body.size()})
		return
	bridge.send_event(peer, FcEvents.Kind.MORE, body)


func _send(bytes: PackedByteArray, reliable: bool) -> void:
	if reliable:
		_news += 1
		_tell(0, Op.NEWS, bytes)
		if _news == NEWS_MAX:
			_refresh.call_deferred()  # not inside the field's own step
		return
	bytes.append(_epoch)
	for peer: int in bridge._ready_peers:
		bridge.link.send_props(peer, bytes)


## Client: one MAP_PROPS event.
func apply(reader: GSNetReader) -> void:
	var op := reader.read_varint()
	var epoch := reader.read_varint()
	var map := reader.read_string()
	var bytes := reader.read_bytes(reader.read_varint())
	if not reader.ok():
		return
	if op == Op.STATE:
		_told.clear()
		_told_map = map
		_told_epoch = epoch
	elif epoch != _told_epoch:
		return
	_told.append(bytes)
	var props: Node = _props_now()
	if props == null or not _same_map():
		return
	if props.field != _field:
		_catch_up()
	elif op == Op.STATE:
		_give_state(bytes)
	else:
		var _ok := _field.receive(bytes)


func _give_state(bytes: PackedByteArray) -> void:
	_field.reset()
	if _field.receive(bytes) or bytes.is_empty():
		return
	# While somebody edits the map the two ends build at their own time: the state that fits is on its way.
	if FcMapLayer.has_phys(_told_map, false):
		GSLog.debug(CHANNEL, "the server's physics props are of another edit of this map", {"map": _told_map, "bytes": bytes.size()})
	else:
		GSLog.warn(CHANNEL, "the server's physics props do not fit this map", {"map": _told_map, "bytes": bytes.size()})


func _same_map() -> bool:
	return bridge.game.map != null and String(bridge.game.map.id) == _told_map


## Client: the map's props are built (again): they are told what was said about them.
func _catch_up() -> void:
	var props: Node = _props_now()
	_field = props.field if props != null else null
	if _field == null or _told.is_empty() or not _same_map():
		return
	_give_state(_told[0])
	for i in range(1, _told.size()):
		var _ok := _field.receive(_told[i])


# hot-script: hook that hands one packet to the native field
## Client: the props that moved. Late, or of a field this end has no state for, is nothing.
func moved(bytes: PackedByteArray) -> void:
	if _field == null or not is_instance_valid(_field) or bytes.size() < 2 or bytes[bytes.size() - 1] != _told_epoch or not _same_map():
		return
	bytes.resize(bytes.size() - 1)
	var _ok := _field.receive(bytes)

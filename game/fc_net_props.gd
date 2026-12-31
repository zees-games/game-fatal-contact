extends GSSimFcPropTransport
## The network side of a map's physics props: what happened and a joiner's state go reliably as the MAP_PROPS sub-kind of
## MORE, the props that moved go unreliably on their own call. A field has an epoch, because a client changes map on its own
## time: it keeps what was said about a map it has not built yet, and drops moves of a field it has no state for.

const FcMapLayer := preload("fc_map_layer.gd")
const CHANNEL := "arena.map_props"

enum Op { NEWS, STATE }

## News sent before everybody is given the whole state again, so a client keeps a short list.
const NEWS_MAX := 64

var bridge: Object = null
var _field: GSPropPhysField = null
var _epoch := 0
var _news := 0
## Server: steps left to the next send of moves, counted down by gs-sim after each step.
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
	props.net_side = self
	var _on: int = props.was_reset.connect(_state.bind(0))
	_state(0)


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

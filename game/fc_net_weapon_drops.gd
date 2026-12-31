extends "fc_net_panes.gd"
## The pickup and dropped-weapon events between server and clients: follows each layer, sends, and mirrors.

const FcContent := preload("fc_content.gd")
const FcWeaponDropEvents := preload("fc_weapon_drop_events.gd")

## The drops layer this bridge last connected to. See [method _watch_drops].
var _watched_drops: Node = null

## The dropped-weapon layer this bridge last connected to.
var _watched_weapon_drops: GSWeaponDrops = null


## Follows the dropped weapons (thrown or left by the dead); server side, every tick, because a map change builds a new layer.
func _watch_weapon_drops() -> void:
	if net == null or not net.is_server or game == null:
		return
	var layer: GSWeaponDrops = game.weapon_drops
	if layer == _watched_weapon_drops:
		return
	_watched_weapon_drops = layer
	if layer != null:
		layer.dropped.connect(_on_weapon_dropped)
		layer.settled.connect(_on_weapon_settled)
		layer.removed.connect(_on_weapon_gone)
		layer.pushed.connect(_on_weapon_pushed)
		layer.ammo_changed.connect(_on_weapon_ammo)


## Tells a joiner of the weapons lying about now, at rest where they lie.
func _send_weapon_drops_signon(peer_id: int) -> void:
	if game == null or game.weapon_drops == null:
		return
	for entry in game.weapon_drops.snapshot():
		_send_event(peer_id, FcEvents.Kind.WEAPON_DROP, _weapon_drop_body(
			int(entry["id"]), entry["state"], entry["at"], Vector3.ZERO, float(entry["life"]), bool(entry["rest"]), int(entry["team"])))


## Follows whichever drops layer the game has and tells every client about each drop and
## each take. Server side, every tick, because a map change builds a new one.
func _watch_drops() -> void:
	if net == null or not net.is_server or game == null:
		return

	var layer: Node = game.drops

	if layer == _watched_drops:
		return

	_watched_drops = layer

	if layer != null:
		layer.dropped.connect(_on_dropped)
		layer.taken.connect(_on_taken)

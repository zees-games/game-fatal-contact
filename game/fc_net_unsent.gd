extends RefCounted

## The players the server has stopped sending this client: farther than the interest radius, or behind the map's PVS.
## Nothing says so on the wire, and the copy held its last pose: a player that stood still, never fired and took no hit,
## while the real one was elsewhere (owner, 2026-12-24, surf_gforce). Such a copy is not drawn and stops no one until
## the server sends it again. Pinned by headless_netaoi.

const FcPlayer := preload("fc_player.gd")
const FcPlayerNet := preload("fc_player_net.gd")

## How far behind the local player's newest state a player's may fall: past the slowest relevance ring and a few lost packets.
const GAP_SEC := 1.5
## Ticks between looks at everyone; the hidden ones are looked at every tick, so one that is sent again shows at once.
const EVERY := 16

## Off keeps every copy where it was last seen, as before.
static var enabled := true

var _hidden: Array[FcPlayerNet] = []
var _replay := false
var _until_look := 0


## One client tick over [param nets] (player id to FcPlayerNet). Ages are server tick against server tick, both from
## snapshots that arrived, so a stalled connection ages nobody.
# hot-script: returns at once on 15 of 16 ticks unless someone is hidden; then a few reads per player and node visibility, which a native call would only add to.
func step(net: GSNetManager, nets: Dictionary, tick_rate: float) -> void:
	for i in range(_hidden.size() - 1, -1, -1):
		var was := _hidden[i]
		if not is_instance_valid(was) or not is_instance_valid(was.player):
			_hidden.remove_at(i)
	_until_look -= 1
	if _hidden.is_empty() and _until_look > 0:
		return
	var now := _own_tick(nets) if enabled else -1
	var oldest := now - int(GAP_SEC * tick_rate)
	for i in range(_hidden.size() - 1, -1, -1):
		var was := _hidden[i]
		if now < 0 or net.interpolator.newest_tick(was.identity.net_id) >= oldest:
			_hidden.remove_at(i)
			was.player.unsent = false
			was.player.visible = true
	if _until_look > 0:
		return
	_until_look = EVERY
	if now < 0:
		return
	for id: int in nets:
		var other: FcPlayerNet = nets[id]
		if other.identity == null or other.identity.predicted or other.player == null or other.player.unsent:
			continue
		var newest: int = net.interpolator.newest_tick(other.identity.net_id)
		if newest >= 0 and newest < oldest:
			_hidden.append(other)
			other.player.unsent = true
			other.player.visible = _replay


## A replay poses the live bodies itself, so while one plays ([param on]) none is hidden.
func replay(on: bool) -> void:
	if on == _replay:
		return
	_replay = on
	for was in _hidden:
		if is_instance_valid(was) and is_instance_valid(was.player):
			was.player.visible = on


## The server tick of this client's own player's newest state, which every snapshot carries; -1 without one.
# hot-script: finds one row, every 16th tick or while someone is hidden.
func _own_tick(nets: Dictionary) -> int:
	for id: int in nets:
		var mine: FcPlayerNet = nets[id]
		if mine.identity != null and mine.identity.predicted:
			return mine.last_state_tick
	return -1

extends RefCounted

## Players the server stopped sending this client (past the interest radius, or behind the map's PVS). The wire says nothing,
## and the copy would hold its last pose, so it is not drawn and stops no one until sent again. Pinned by headless_netaoi.

const FcPlayer := preload("fc_player.gd")
const FcPlayerNet := preload("fc_player_net.gd")

## How far behind the local player's newest state a player's may fall: past the slowest relevance ring and a few lost packets.
const GAP_SEC := 1.5
## Ticks between looks at everyone; the hidden ones are looked at every tick, so one that is sent again shows at once.
const EVERY := 16

## Off keeps every copy where it was last seen, as before.
static var enabled := true
## Cvar `cl_net_unsent_native`: false walks the players in script.
static var native := true

const HOOKS: PackedStringArray = ["newest_tick"]

var _hidden: Array[FcPlayerNet] = []
var _replay := false
var _until_look := 0
var _native: Object = null
var _native_for: GSNetInterpolator = null


## One client tick over [param nets] (player id to FcPlayerNet). Ages are server tick against server tick, both from
## snapshots that arrived, so a stalled connection ages nobody.
# hot-script: returns at once on 15 of 16 ticks unless someone is hidden; then GSSimNetUnsent.step, and this loop without it.
func step(net: GSNetManager, nets: Dictionary, tick_rate: float) -> void:
	_until_look -= 1
	if _hidden.is_empty() and _until_look > 0:
		return
	if _answers(net.interpolator):
		var look := _until_look <= 0
		if look:
			_until_look = EVERY
		_native.step(nets, _hidden, net.interpolator, int(GAP_SEC * tick_rate), enabled, look, _replay)
		return
	for i in range(_hidden.size() - 1, -1, -1):
		var was := _hidden[i]
		if not is_instance_valid(was) or not is_instance_valid(was.player):
			_hidden.remove_at(i)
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


## Whether gs-sim takes the whole step: asked once per interpolator, and not of one with its own newest_tick.
# hot-script: a cached answer, asked again only when the interpolator is another one.
func _answers(interpolator: GSNetInterpolator) -> bool:
	if interpolator != _native_for:
		_native_for = interpolator
		_native = null
		if GSSim.has(&"net_unsent") and not GSNativeHooks.overridden(interpolator, GSNetInterpolator, HOOKS, "unsent players"):
			_native = ClassDB.instantiate(&"GSSimNetUnsent")
	return native and _native != null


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

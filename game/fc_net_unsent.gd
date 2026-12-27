extends RefCounted

## Players the server stopped sending this client (past the interest radius, or behind the map's PVS). The wire says nothing,
## and the copy would hold its last pose, so it is not drawn and stops no one until sent again. Pinned by headless_netaoi.

const FcPlayerNet := preload("fc_player_net.gd")

## How far behind the local player's newest state a player's may fall: past the slowest relevance ring and a few lost packets.
const GAP_SEC := 1.5
## Ticks between looks at everyone; the hidden ones are looked at every tick, so one that is sent again shows at once.
const EVERY := 16

## Off keeps every copy where it was last seen, as before.
static var enabled := true

const HOOKS: PackedStringArray = ["newest_tick"]

var _hidden: Array[FcPlayerNet] = []
var _replay := false
var _until_look := 0
var _native: Object = null
var _native_for: GSNetInterpolator = null


## One client tick over [param nets] (player id to FcPlayerNet). Ages are server tick against server tick, both from
## snapshots that arrived, so a stalled connection ages nobody.
# native-twin: GSSimNetUnsent.step
func step(net: GSNetManager, nets: Dictionary, tick_rate: float) -> void:
	_until_look -= 1
	if _hidden.is_empty() and _until_look > 0:
		return
	if net.interpolator != _native_for:
		_make_native(net.interpolator)
	var look := _until_look <= 0
	if look:
		_until_look = EVERY
	if _native != null:
		_native.step(nets, _hidden, net.interpolator, int(GAP_SEC * tick_rate), enabled, look, _replay)


## A replay poses the live bodies itself, so while one plays ([param on]) none is hidden: from the next [method step].
func replay(on: bool) -> void:
	_replay = on


## Once per interpolator. One with its own newest_tick is asked it (the pass's `scripted`). Without gs-sim nobody is hidden.
func _make_native(interpolator: GSNetInterpolator) -> void:
	_native_for = interpolator
	_native = ClassDB.instantiate(&"GSSimNetUnsent") if GSSim.has(&"net_unsent") else null
	if _native != null:
		_native.set(&"scripted", GSNativeHooks.overridden(interpolator, GSNetInterpolator, HOOKS, "unsent players"))

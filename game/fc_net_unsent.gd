extends RefCounted

## Players the server stopped sending this client (past the interest radius, or behind the map's PVS). The wire says nothing,
## and the copy would hold its last pose, so it is not drawn and stops no one until sent again. Pinned by headless_netaoi. [code]GSSimFcClientTick[/code] runs the look at them.

const FcPlayerNet := preload("fc_player_net.gd")

## Off keeps every copy where it was last seen, as before.
static var enabled := true

const HOOKS: PackedStringArray = ["newest_tick"]

var _hidden: Array[FcPlayerNet] = []
var _replay := false
var _until_look := 0
var _native: Object = null
var _native_for: GSNetInterpolator = null


## A replay poses the live bodies itself, so while one plays ([param on]) none is hidden: from the next tick.
func replay(on: bool) -> void:
	_replay = on


## Once per interpolator. One with its own newest_tick is asked it (the pass's `scripted`). Without gs-sim nobody is hidden.
func _make_native(interpolator: GSNetInterpolator) -> void:
	_native_for = interpolator
	_native = ClassDB.instantiate(&"GSSimNetUnsent") if GSSim.has(&"net_unsent") else null
	if _native != null:
		_native.set(&"scripted", GSNativeHooks.overridden(interpolator, GSNetInterpolator, HOOKS, "unsent players"))

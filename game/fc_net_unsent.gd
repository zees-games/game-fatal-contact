extends GSSimNetUnsentHost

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

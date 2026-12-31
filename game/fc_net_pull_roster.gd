extends RefCounted
## The players' net pulls in gs-sim (docs/native-server-tick.md): [code]GSSimNetPullRoster[/code] pulls every net with the
## stock hooks whole. It leaves [code]fc_net_pull_batch.gd[/code] those with hooks of their own or a wire width only the
## script holds.

## Pulls made here since start.
static var pulls: int = 0

## Players the last [method pull] pulled.
var taken: int = 0

var _native: Object = null
var _missing := false


## The native loop, or null when gs-sim lacks it.
func make_native() -> Object:
	if _native != null or _missing:
		return _native
	# An older library leaves first pulls, exact copies and carry masks to a script gather that is gone.
	_missing = not (GSSim.has(&"net_pull_roster") and ClassDB.class_has_method(&"GSSimNetPullRoster", &"carry_table"))
	if _missing:
		GSLog.warn("fc.net_pull", "gs-sim has no GSSimNetPullRoster.carry_table (library missing or older): every player pulls alone")
		return null
	_native = ClassDB.instantiate(&"GSSimNetPullRoster")
	return _native

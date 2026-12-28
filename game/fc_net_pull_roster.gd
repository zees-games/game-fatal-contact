extends RefCounted
## The players' net pulls in gs-sim (docs/native-server-tick.md): [code]GSSimNetPullRoster[/code] pulls every net with the
## stock hooks whole. It leaves [code]fc_net_pull_batch.gd[/code] those with hooks of their own or a wire width only the
## script holds.

const FcNetPullWeapons := preload("fc_net_pull_weapons.gd")

const NET_HOOKS: PackedStringArray = ["batch_wants", "_server_owned"]

## Pulls made here since start.
static var pulls: int = 0

## Players the last [method pull] pulled.
var taken: int = 0

var _native: Object = null
var _missing := false
var _stock: Script = null


## The native loop, or null when gs-sim lacks it.
func ready() -> Object:
	if _native != null or _missing:
		return _native
	# An older library leaves first pulls, exact copies and carry masks to a script gather that is gone.
	_missing = not (GSSim.has(&"net_pull_roster") and ClassDB.class_has_method(&"GSSimNetPullRoster", &"carry_table"))
	if _missing:
		GSLog.warn("fc.net_pull", "gs-sim has no GSSimNetPullRoster.carry_table (library missing or older): every player pulls alone")
		return null
	_native = ClassDB.instantiate(&"GSSimNetPullRoster")
	_native.setup(_is_plain)
	_native.code_fittings(FcNetPullWeapons.fitted_code)
	return _native


## Whether [param net] pulls as the stock player net does.
func _is_plain(net: Object) -> bool:
	if _stock == null:
		# Loaded, not preloaded: the net's script reaches this one.
		_stock = load((get_script() as Script).resource_path.get_base_dir().path_join("fc_player_net.gd"))
	return not GSNativeHooks.overridden(net, _stock, NET_HOOKS, "net pull roster")

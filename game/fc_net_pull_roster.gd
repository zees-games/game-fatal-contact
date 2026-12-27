extends RefCounted
## The players' net pulls in gs-sim (docs/native-server-tick.md): [code]GSSimNetPullRoster[/code] pulls every net with the
## stock hooks whole. It leaves [code]fc_net_pull_batch.gd[/code] those with hooks of their own or a wire width only the
## script holds.

const FcNetPullWeapons := preload("fc_net_pull_weapons.gd")
const FcWalkViews := preload("fc_walk_views.gd")
const Roles := preload("fc_weapon_roles.gd")

## The bits of [code]pull[/code]'s gates.
const DUE := 1
const SKIP_IDLE := 2
const HOLD := 4
const VIEWS := 8

const NET_HOOKS: PackedStringArray = ["batch_wants", "_pull_rest", "_pull_exact", "_server_owned"]

## Pulls made here since start.
static var pulls: int = 0

## Players the last [method pull] pulled.
var taken: int = 0

var _native: Object = null
var _missing := false
# Whether gs-sim writes the carry words itself (GSSimNetPullRoster.carry_table).
var _carries := false
var _hold := false
var _left: Array[Object] = []
var _stock: Script = null


## The native loop, or null when gs-sim lacks it.
func ready() -> Object:
	if _native != null or _missing:
		return _native
	# An older library leaves first pulls and exact copies to a script gather that is gone.
	_missing = not (GSSim.has(&"net_pull_roster") and ClassDB.class_has_method(&"GSSimNetPullRoster", &"whole"))
	if _missing:
		GSLog.warn("fc.net_pull", "gs-sim has no whole GSSimNetPullRoster (library missing or older than API 204): every player pulls alone")
		return null
	_native = ClassDB.instantiate(&"GSSimNetPullRoster")
	_native.setup(_is_plain)
	_native.code_fittings(FcNetPullWeapons.fitted_code)
	_carries = ClassDB.class_has_method(&"GSSimNetPullRoster", &"carry_table")
	return _native


## Pulls [param nets] for [param tick] into [param batch] (GSSimFpsNetPullBatch); returns those left to the script.
func pull(nets: Array, tick: int, batch: Object, timer_scale: float) -> Array:  # perf-lint: allow untyped_array the batch's callers pass plain and typed net lists
	taken = 0
	var native := ready()
	if native == null or nets.is_empty():
		return nets
	var first: Object = nets[0]
	if first.player == null or first.player.state_row == null:
		return nets
	var table: Object = first.player.state_row._table
	if table == null:
		return nets
	var hold: bool = first.hold_subquantum
	if hold != _hold:
		# Every row was written with the other widths.
		native.clear()
		_hold = hold
	var bridge: Object = first.bridge
	var gates := int(hold) * HOLD + int(first.skip_idle_pull) * SKIP_IDLE
	if bridge == null or bridge.snapshot_due():
		gates += DUE
	if FcWalkViews.table == table:
		gates += VIEWS
	if _carries:
		native.carry_table(Roles.wire_ids())
	var left: PackedInt32Array = native.pull(nets, tick, bridge, batch, table, gates, timer_scale)
	_left.clear()
	for i in left:
		_left.append(nets[i])
	taken = native.pulled()
	pulls += taken
	FcWalkViews.used += native.views()
	return _left


## Whether [param net] pulls as the stock player net does.
func _is_plain(net: Object) -> bool:
	if _stock == null:
		# Loaded, not preloaded: the net's script reaches this one.
		_stock = load((get_script() as Script).resource_path.get_base_dir().path_join("fc_player_net.gd"))
	return not GSNativeHooks.overridden(net, _stock, NET_HOOKS, "net pull roster")

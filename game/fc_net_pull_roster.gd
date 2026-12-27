extends RefCounted
## The players' net pulls gathered in gs-sim (cvar sv_net_pull_roster, docs/native-server-tick.md): [code]GSSimNetPullRoster[/code]
## reads each net [code]fc_net_pull_batch.gd[/code] walks in script, writes its weapon and vitals where they moved, and leaves it
## those on their first pull or with a new owner, arsenal or wire width.

const FcNetPullWeapons := preload("fc_net_pull_weapons.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcWalkViews := preload("fc_walk_views.gd")

## The bits of [code]pull[/code]'s gates.
const DUE := 1
const SKIP_IDLE := 2
const HOLD := 4
const VIEWS := 8

## Values in the player net's exact copy ([code]fc_player_net_vars.gd[/code] takes the same constant).
const EXACT_FLOATS := GSFpsNetSync.EXACT_FLOATS

const NET_HOOKS: PackedStringArray = ["batch_wants", "_pull_rest", "_pull_exact", "_server_owned"]

## cvar sv_net_pull_roster: 1 gathers the players' net pulls in gs-sim, 0 with the script loop (the fallback).
static var enabled := true
## Pulls made here since start.
static var pulls: int = 0

## Players the last [method pull] pulled.
var taken: int = 0

var _native: Object = null
var _missing := false
var _hold := false
var _left: Array[Object] = []
var _stock: Script = null


## The native loop, or null when it is off or gs-sim lacks it.
func ready() -> Object:
	if _native != null or not enabled or _missing:
		return _native if enabled else null
	_missing = not GSSim.has(&"net_pull_roster")
	if _missing:
		FcNativePhases.warn_lacks("sv_net_pull_roster", "GSSimNetPullRoster")
		return null
	_native = ClassDB.instantiate(&"GSSimNetPullRoster")
	_native.setup(_is_plain)
	# An older library leaves every changed weapon and vital to the script.
	if ClassDB.class_has_method(&"GSSimNetPullRoster", &"code_fittings"):
		_native.code_fittings(FcNetPullWeapons.fitted_code)
	# An older library names every owned net in owners(), and pull copies those in script.
	var _copies: bool = ClassDB.class_has_method(&"GSSimNetPullRoster", &"own_copies") and _native.own_copies(EXACT_FLOATS)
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
	var left: PackedInt32Array = native.pull(nets, tick, bridge, batch, table, gates, timer_scale)
	_left.clear()
	for i in left:
		_left.append(nets[i])
	taken = native.pulled()
	pulls += taken
	FcWalkViews.used += native.views()
	for i: int in native.owners():
		var net: Object = nets[i]
		net._pull_exact(net.player.controller.state)
		net.net_carry = net._carry.mask(net.player.arsenal)
		net.net_carry_hi = net._carry.hi
	return _left


## Whether [param net] pulls as the stock player net does.
func _is_plain(net: Object) -> bool:
	if _stock == null:
		# Loaded, not preloaded: the net's script reaches this one.
		_stock = load((get_script() as Script).resource_path.get_base_dir().path_join("fc_player_net.gd"))
	return not GSNativeHooks.overridden(net, _stock, NET_HOOKS, "net pull roster")

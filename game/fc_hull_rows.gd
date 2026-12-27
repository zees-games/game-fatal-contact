extends RefCounted
## The hulls a lag-compensated mover stops at, in one gs-sim call: on a client over [method FcHullNear.between]'s rows, on the
## server over the hull grid's candidates off the lag-compensation ring. Both also give each hull the height the player had
## where the mover saw their feet; the script loop (a game with its own hooks or body rules, an older library) gives the present one.

const FcGame := preload("fc_game.gd")
const FcNativePhases := preload("fc_native_phases.gd")

const GAME_HOOKS: PackedStringArray = ["_add_hull_at"]
const RULE_HOOKS: PackedStringArray = ["blocks"]
## What [method lagged] answers in place of, on the game and on the bridge that set [member FcGame.remote_feet_fn].
const LAGGED_HOOKS: PackedStringArray = ["_add_hull", "unlag_position_at", "unlag_position_between", "unlag_crouch_at", "unlag_crouch_between"]
const BRIDGE_HOOKS: PackedStringArray = ["remote_feet", "remote_view", "_remote_feet_at", "_view_older", "_position_wire"]
const BRIDGE := "fc_net_bridge_late.gd"

## Cvar `cl_hull_rows`: 0 reads each row in script.
static var enabled := true

var _native: Object = null
var _game: Object = null
var _lagged := false
var _viewed := false
var _view := PackedFloat64Array([0.0, -1.0, 0.0])
## The bridge [method lagged_view] last looked at for hooks of its own, and what it found.
var _bridge: Object = null
var _bridge_hooked := false


func _init(game: Object) -> void:
	_game = game
	if not GSSim.has(&"hull_rows"):
		FcNativePhases.warn_lacks("cl_hull_rows", "GSSimHullRows")
	elif not GSNativeHooks.overridden(game, FcGame, GAME_HOOKS, "hull rows"):
		_native = ClassDB.instantiate(&"GSSimHullRows")
		_viewed = _native.has_method(&"viewed")
		_lagged = _native.has_method(&"lagged") and not GSNativeHooks.overridden(game, FcGame, LAGGED_HOOKS, "lagged hulls")


## Whether [param rules] can be answered for here.
func ready(rules: GSPlayerBodyRules) -> bool:
	return enabled and _native != null and not GSNativeHooks.overridden(rules, GSPlayerBodyRules, RULE_HOOKS, "hull rows")


## The hulls player [param id] at [param me_at] stops at, of [param rows].
## native-twin: GSSimHullRows.against
func against(rows: PackedFloat64Array, ids: PackedInt64Array, roster: Array, id: int, me_at: Vector3, coarse: float, reach: float, pair: Callable) -> Array:  # perf-lint: allow untyped_array the hull list the controller takes
	return _native.against(rows, ids, roster, id, me_at, coarse, reach, pair)


## The `[at, older, span]` view and the bridge's wire rounding [method lagged] reads player [param id] at on [param tick];
## false when the server cannot answer that way (an older library, no ring, or a feet hook that is not the bridge's).
func lagged_view(id: int, tick: int, rules: GSPlayerBodyRules) -> bool:
	if not _lagged or not ready(rules):
		return false
	var feet: Callable = _game.remote_feet_fn
	var view: Callable = _game.remote_view_fn
	var bridge: Object = feet.get_object()
	if bridge == null or not view.is_valid() or view.get_object() != bridge or feet.get_method() != &"remote_feet":
		return false
	if bridge != _bridge:
		_bridge = bridge
		var stock: Script = load((get_script() as Script).resource_path.get_base_dir().path_join(BRIDGE))  # perf-lint: allow all once per bridge
		_bridge_hooked = GSNativeHooks.overridden(bridge, stock, BRIDGE_HOOKS, "lagged hulls")
	if _bridge_hooked:
		return false
	_view = view.call(id, tick)
	return _view.size() == 3


## The hulls player [param id] stops at among the roster indices [param cand], after [method lagged_view] said true.
func lagged(cand: Array, ids: PackedInt64Array, roster: Array, id: int, me_at: Vector3, coarse: float, reach: float, pair: Callable, ring: Object) -> Array:  # perf-lint: allow untyped_array the hull list the controller takes
	return _native.lagged(cand, ids, roster, id, me_at, coarse, reach, pair, ring, _view, _game.remote_wire)


## [method against] with each hull at the height gs-net drew that player at, read over [param near]'s view; null when it cannot.
func viewed(rows: PackedFloat64Array, ids: PackedInt64Array, roster: Array, id: int, me_at: Vector3, coarse: float, reach: float, pair: Callable, near: Object, cut: float) -> Variant:
	if not _viewed or near.interpolator() == null:
		return null
	_view[0] = near.view_tick
	_view[1] = near.view_older
	_view[2] = near.view_newer - near.view_older
	return _native.viewed(rows, ids, roster, id, me_at, coarse, reach, pair, near.interpolator(), near.net_ids(), &"net_crouch", _view, cut)

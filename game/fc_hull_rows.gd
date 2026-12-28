extends RefCounted
## The hulls a lag-compensated mover stops at, in one gs-sim call: on a client over [method FcHullNear.between]'s rows, on the
## server over the hull grid's candidates off the lag-compensation ring. Both also give each hull the height the player had
## where the mover saw their feet. A game with its own hooks or body rules is walked by `GSSimFcHulls`, which asks them.

const FcGame := preload("fc_game.gd")
const FcNativePhases := preload("fc_native_phases.gd")

const GAME_HOOKS: PackedStringArray = ["_add_hull_at"]
## The hook that makes gs-sim's walk ask the game for each player.
const WALK_HOOKS: PackedStringArray = ["_add_hull"]
const RULE_HOOKS: PackedStringArray = ["blocks"]
## What [method lagged] answers in place of, on the game and on the bridge that set [member FcGame.remote_feet_fn].
const LAGGED_HOOKS: PackedStringArray = ["_add_hull", "unlag_position_at", "unlag_position_between", "unlag_crouch_at", "unlag_crouch_between"]
const BRIDGE_HOOKS: PackedStringArray = ["remote_feet", "remote_view", "_remote_feet_at", "_view_older", "_position_wire"]
const BRIDGE := "fc_net_bridge_late.gd"

## Cvar `cl_hull_rows`: 0 reads each row in script.
static var enabled := true

## A game defines [code]_add_hull[/code] or [code]_add_hull_at[/code] again, so [code]GSSimFcHulls[/code] calls it.
var add_hooked := false
var row_hooked := false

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
	add_hooked = GSNativeHooks.overridden(game, FcGame, WALK_HOOKS, "hull walk")
	row_hooked = GSNativeHooks.overridden(game, FcGame, GAME_HOOKS, "hull rows")
	if not GSSim.has(&"hull_rows"):
		FcNativePhases.warn_lacks("cl_hull_rows", "GSSimHullRows")
	elif not GSNativeHooks.overridden(game, FcGame, GAME_HOOKS, "hull rows"):
		_native = ClassDB.instantiate(&"GSSimHullRows")
		_viewed = _native.has_method(&"viewed")
		_lagged = _native.has_method(&"lagged") and not GSNativeHooks.overridden(game, FcGame, LAGGED_HOOKS, "lagged hulls")


## Whether [param rules] can be answered for here.
# hot-script: hook whether the game's own body rules answer, so gs-sim may not
func ready(rules: GSPlayerBodyRules) -> bool:
	return enabled and _native != null and not GSNativeHooks.overridden(rules, GSPlayerBodyRules, RULE_HOOKS, "hull rows")


## What answers whether two players block each other: the rules' pair rule, or their own [code]blocks[/code] where a game
## defines it again.
func pair_of(rules: GSPlayerBodyRules) -> Callable:
	if GSNativeHooks.overridden(rules, GSPlayerBodyRules, RULE_HOOKS, "hull rows"):
		return Callable(rules, &"blocks")
	return rules.pair_fn


## The hulls player [param id] at [param me_at] stops at, of [param rows].
## native-twin: GSSimHullRows.against
func against(rows: PackedFloat64Array, ids: PackedInt64Array, roster: Array, id: int, me_at: Vector3, coarse: float, reach: float, pair: Callable) -> Array:  # perf-lint: allow untyped_array the hull list the controller takes
	return _native.against(rows, ids, roster, id, me_at, coarse, reach, pair)


## Adds to [param out] the hulls player [param id] stops at among the roster indices [param cand], each as the player's view
## of [param tick] had it on [param ring]. False, adding nothing, when gs-sim cannot answer that way (an older library, no
## ring, a feet hook that is not the bridge's, or a game or bridge with hooks of its own).
## native-twin: GSSimHullRows.lagged
func lagged(out: Array, cand: Array, id: int, tick: int, me_at: Vector3, coarse: float, rules: GSPlayerBodyRules, ring: Object) -> bool:  # perf-lint: allow untyped_array the hull list the controller takes
	if ring == null or not _lagged or not ready(rules):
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
	if _view.size() != 3:
		return false
	out.append_array(_native.lagged(cand, _game._roster_ids, _game._roster, id, me_at, coarse, FcGame.HULL_REACH_SQ, rules.pair_fn, ring, _view, _game.remote_wire))
	return true


## [method against] with each hull at the height gs-net drew that player at, read over [param near]'s view; as
## [method against] alone when gs-sim cannot.
## native-twin: GSSimHullRows.viewed
func viewed(rows: PackedFloat64Array, ids: PackedInt64Array, roster: Array, id: int, me_at: Vector3, coarse: float, reach: float, pair: Callable, near: Object, cut: float) -> Array:  # perf-lint: allow untyped_array the hull list the controller takes
	if not _viewed or near.native_interpolator == null:
		return against(rows, ids, roster, id, me_at, coarse, reach, pair)
	_view[0] = near.view_tick
	_view[1] = near.view_older
	_view[2] = near.view_newer - near.view_older
	return _native.viewed(rows, ids, roster, id, me_at, coarse, reach, pair, near.native_interpolator, near.net_ids, &"net_crouch", _view, cut)

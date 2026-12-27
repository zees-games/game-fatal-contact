extends RefCounted
## Which roster players can stand near a point, asked of gs-net's interpolator in one gs-sim call, for a gather with no
## grid filed ([method FcGame.solid_hulls_for] on a client: its prediction and every replay). A prefilter only: the
## caller runs its own tests on the players named, in roster order, so the hulls are the whole-roster scan's.

## Cvar `cl_hull_near`: 0 scans the whole roster in script.
static var enabled := true

## Metres added to the reach asked for: a mirrored player's state is its last draw or a sample just read, in the wire's
## rounding.
const MARGIN := 1.0
## Gathers before the ids are read again: with every player known, and while one is not mirrored yet.
const KEEP_COMPLETE := 256
const KEEP_PARTIAL := 32

## `(mover_id, tick) -> bool`, the bridge's: writes the view [method between] reads at to [member view_older],
## [member view_newer] and [member view_tick]. False when the mover's view is not one to read so.
var view_fn := Callable()
var view_older := -1
var view_newer := -1
var view_tick := 0.0

var _interpolator: Object = null
var _between := false
var _behaviours: Dictionary = {}
var _net_ids := PackedInt64Array()
var _gen := -1
var _known := -1
var _left := 0


func _init(view := Callable()) -> void:
	view_fn = view


## Reads from [param interpolator] from now on (null: every answer is null). [param behaviours] is the bridge's own
## session id -> FcPlayerNet dictionary, kept by reference.
func bind(interpolator: Object, behaviours: Dictionary) -> void:
	_interpolator = interpolator if interpolator != null and interpolator.has_method(&"near_ids") else null
	_between = _interpolator != null and _interpolator.has_method(&"near_between")
	_behaviours = behaviours
	_gen = -1


## Indices into [param ids] (the roster, at generation [param gen]), ascending, of the players that can be within
## [param reach_sq] of [param at]; null when gs-net or gs-sim cannot say.
func near(ids: PackedInt64Array, gen: int, at: Vector3, reach_sq: float) -> Variant:
	if _interpolator == null:
		return null
	_left -= 1
	if gen != _gen or _behaviours.size() != _known or _left < 0:
		_read_ids(ids, gen)
	var reach := sqrt(reach_sq) + MARGIN
	return _interpolator.near_ids(_net_ids, &"net_position", at, reach * reach)  # perf-lint: allow dynamic_call one call per gather, replaces a script loop over the roster


## Rows of 5 (`index, known, x, y, z`, gs-net's `near_between`), in roster order: the players of [param ids] whose feet,
## where [param mover_id]'s view of [param tick] had them, are within [param reach_sq] of [param at] (known 1), and
## those with no such reading, for the caller to place where they stand (known 0). Null when it cannot say.
func between(ids: PackedInt64Array, gen: int, mover_id: int, tick: int, at: Vector3, near_sq: float, reach_sq: float, cut: float) -> Variant:
	if not _between or not view_fn.is_valid() or not view_fn.call(mover_id, tick):
		return null
	_left -= 1
	if gen != _gen or _behaviours.size() != _known or _left < 0:
		_read_ids(ids, gen)
	var near := sqrt(near_sq) + MARGIN
	return _interpolator.near_between(_net_ids, &"net_position", at, near * near, reach_sq, view_older, view_newer, view_tick, cut)  # perf-lint: allow dynamic_call one call per gather, replaces a script loop over the players near


## gs-sim's interpolator behind gs-net's, when it keeps the draws [method between] reads; else null.
func interpolator() -> Object:
	return _interpolator.get(&"_native") if _between else null


## The net ids [method between] asked with, in roster order.
func net_ids() -> PackedInt64Array:
	return _net_ids


## A player with no net id yet is filed as -1, which the interpolator does not know and so always names.
func _read_ids(ids: PackedInt64Array, gen: int) -> void:
	_net_ids.resize(ids.size())
	var complete := true
	for i in range(ids.size()):
		var behaviour: GSNetBehaviour = _behaviours.get(ids[i])
		var net_id: int = behaviour.identity.net_id if behaviour != null and behaviour.identity != null else 0
		complete = complete and net_id > 0
		_net_ids[i] = net_id if net_id > 0 else -1
	_gen = gen
	_known = _behaviours.size()
	_left = KEEP_COMPLETE if complete else KEEP_PARTIAL

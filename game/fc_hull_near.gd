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

var _interpolator: Object = null
var _behaviours: Dictionary = {}
var _net_ids := PackedInt64Array()
var _gen := -1
var _known := -1
var _left := 0


## Reads from [param interpolator] from now on (null: every answer is null). [param behaviours] is the bridge's own
## session id -> FcPlayerNet dictionary, kept by reference.
func bind(interpolator: Object, behaviours: Dictionary) -> void:
	_interpolator = interpolator if interpolator != null and interpolator.has_method(&"near_ids") else null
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

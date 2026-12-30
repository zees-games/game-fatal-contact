extends RefCounted

## The players near a thrown knife lying still, for gs-weapon's knives ([code]near_ids[/code]): gs-sim names them off the rows the
## motor keeps. A superset: the knives test the reach of each player named.

const FcSideLoops := preload("fc_side_loops.gd")

var _native: Object = FcSideLoops.make_native(&"GSSimFcNear", &"near_knives")
## Returns the resident player table, or null.
var _table: Callable


func _init(table: Callable) -> void:
	_table = table


## The living players who may be within [param reach] of one of [param knives], lowest id first.
# native-twin: GSSimFcNear.near_knives
func ids(knives: PackedVector3Array, reach: float) -> PackedInt64Array:
	return _native.near_knives(_table.call(), knives, reach)

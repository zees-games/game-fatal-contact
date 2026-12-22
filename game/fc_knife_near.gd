extends RefCounted

## The players near a thrown knife lying still, for gs-weapon's knives ([code]near_ids[/code]): gs-sim names them off the rows the
## motor keeps (`fc_player_zones.gd`). A superset: the knives test the reach of each player named.

const FcPlayerZones := preload("fc_player_zones.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## Metres added to the reach; the knives take a player as 1.8 m tall whatever the avatar's hull is.
const SPARE := 2.0

var _zones := FcPlayerZones.new()
## Returns the resident player table, or null.
var _table: Callable


func _init(table: Callable) -> void:
	_table = table


## The living players who may be within [param reach] of one of [param knives], lowest id first, or null for the script's walk.
func ids(knives: PackedVector3Array, reach: float) -> Variant:
	if not FcSideLoops.knives:
		return null
	var half := Vector3.ONE * (reach + SPARE)
	var rows := PackedFloat32Array()  # perf-lint: allow alloc once a tick while a knife lies about
	for at in knives:
		FcPlayerZones.append(rows, AABB(at - half, half * 2.0))
	var near: Variant = _zones.near_rows(rows, _table.call(), true)
	if near == null:
		return null
	var sorted: PackedInt64Array = near
	sorted.sort()
	return sorted

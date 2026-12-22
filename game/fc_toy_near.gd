extends RefCounted

## The players near one of the map's loose toys (balls, cones), so only they are pushed against gs-props' toy box: gs-sim names
## them off the rows the motor keeps (`fc_player_zones.gd`). A superset: the box tests each player named.

const FcPlayerZones := preload("fc_player_zones.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## The reach of [method GSPropBodyBox.push_from] past a toy's own radius, and a little over, in metres.
const REACH := 4.5

var _zones := FcPlayerZones.new()


## The living players who may be within reach of one of [param toys], lowest id first, or null for the script's walk.
func ids(toys: GSPropBodyBox, table: Object) -> Variant:
	if not FcSideLoops.toys or table == null:
		return null
	var rows := PackedFloat32Array()  # perf-lint: allow alloc once a tick on a map with toys
	for toy: Variant in toys.toys:
		if not is_instance_valid(toy):
			continue
		var t: GSPropBody = toy
		if t.body == null or not t.pushable:
			continue
		var half := Vector3.ONE * (REACH + t._radius)
		var box := AABB(t.global_position - half, half * 2.0)
		FcPlayerZones.append(rows, box.merge(AABB(t.body.global_position - half, half * 2.0)))
	var near: Variant = _zones.near_rows(rows, table, true)
	if near == null:
		return null
	var sorted: PackedInt64Array = near
	sorted.sort()
	return sorted

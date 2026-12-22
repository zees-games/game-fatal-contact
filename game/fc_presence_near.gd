extends RefCounted

## The players near anything a round is about, for gs-objective's one walk over the living: gs-sim names them off the rows
## the motor keeps ([code]GSSimPlayerZones[/code], through `fc_player_zones.gd`). A superset: every area and flag still tests
## each player named, so far players are only left out where no test could have passed.

const FcPlayerZones := preload("fc_player_zones.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## Metres added around an area or a flag.
const SPARE := 0.5

var _zones := FcPlayerZones.new()
## The set [member _areas] was read from; a new layout is a new set.
var _set: GSObjectiveSet = null
var _areas := PackedFloat32Array()
## False when an objective of the set can be anywhere, or is of a kind this file does not know.
var _bounded := false


## The ids near an area or a flag of [param of], lowest first, or null for the script's own walk over everybody.
func ids(of: GSObjectiveSet, table: Object) -> Variant:
	if of == null or table == null or not FcSideLoops.presence:
		return null
	if of != _set:
		_set = of
		_bounded = _read_areas(of)
	if not _bounded:
		return null
	var flags := of.flags()
	var rows := _areas if flags.is_empty() else _areas.duplicate()  # perf-lint: allow alloc once a tick, two flags; a packed array is shared, not copied
	for flag in flags:
		FcPlayerZones.append(rows, _around(flag.at, Vector3.ONE * flag.def.flag_touch_radius))
	var near: Variant = _zones.near_rows(rows, table, true)
	if near == null:
		return null
	var sorted: PackedInt64Array = near
	sorted.sort()
	return sorted


func _read_areas(of: GSObjectiveSet) -> bool:
	var rows := PackedFloat32Array()
	_areas = rows
	for objective in of.objectives:
		var def: GSObjectiveDef = objective.def
		if def.kind == GSObjectiveDef.Kind.FLAG:
			continue
		if def.kind != GSObjectiveDef.Kind.CAPTURE and def.kind != GSObjectiveDef.Kind.HOLDOUT:
			return false
		var area := def.area
		if area == null:
			return false
		match area.shape:
			GSObjectiveArea.Shape.SPHERE:
				FcPlayerZones.append(rows, _around(area.centre, Vector3.ONE * area.radius))
			GSObjectiveArea.Shape.CYLINDER:
				FcPlayerZones.append(rows, _around(area.centre, Vector3(area.radius, area.half_height, area.radius)))
			GSObjectiveArea.Shape.BOX:
				FcPlayerZones.append(rows, _around(area.centre, area.half_extents))
			_:
				return false
	return true


static func _around(at: Vector3, half: Vector3) -> AABB:
	var reach := half + Vector3.ONE * SPARE
	return AABB(at - reach, reach * 2.0)

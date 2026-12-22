extends RefCounted

## The players near one of the map's boxes, from gs-sim ([code]GSSimPlayerZones[/code]): the walk over the roster is native, off
## the rows the motor keeps. A superset: the caller tests each player named, so its rules stay its own.

const FcSideLoops := preload("fc_side_loops.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const CLASS := &"GSSimPlayerZones"

var _native: Object = null
var _asked := false
## What the boxes were last taken from; a map that changes its volumes makes a new list.
var _from: Variant = null
var _body := Vector3.ZERO


## Who may touch a box of [param volumes] (dictionaries with a [code]box[/code]), or null for the script's own walk.
func near(volumes: Array[Dictionary], table: Object, below: float) -> Variant:
	if not _ready_on(table):
		return null
	if not is_same(_from, volumes):
		_from = volumes
		var rows := PackedFloat32Array()
		for v in volumes:
			append(rows, v["box"])
		_native.set_boxes(rows)
	_size(below)
	return _native.touching(table)  # perf-lint: allow dynamic_call one call a tick; an older gs-sim has no such class


## As [method near] over the one box [param box]; [param on] is the caller's own switch.
func near_box(box: AABB, table: Object, on: bool = FcSideLoops.player_zones) -> Variant:
	if not _ready_on(table, on):
		return null
	if _from != box:
		_from = box
		var rows := PackedFloat32Array()
		append(rows, box)
		_native.set_boxes(rows)
	_size(0.0)
	return _native.touching(table)  # perf-lint: allow dynamic_call one call a tick; an older gs-sim has no such class


## As [method near] over [param rows], six floats a box (position, then size); [param on] is the caller's own switch.
func near_rows(rows: PackedFloat32Array, table: Object, on: bool) -> Variant:
	if not _ready_on(table, on):
		return null
	if not _from is PackedFloat32Array or _from != rows:
		_from = rows
		_native.set_boxes(rows)
	_size(0.0)
	return _native.touching(table)  # perf-lint: allow dynamic_call one call an area; an older gs-sim has no such class


func _ready_on(table: Object, on: bool = FcSideLoops.player_zones) -> bool:
	if table == null or not on:
		return false
	if not _asked:
		_asked = true
		_native = FcSideLoops.create(true, CLASS)
	return _native != null


## The hull's sizes, written when the avatar's cvars moved them.
func _size(below: float) -> void:
	var body := Vector3(FcPlayerTunables.radius_m(), below, FcPlayerTunables.stand_height_m())
	if body != _body:
		_body = body
		_native.set_body(body.x, body.y, body.z)


static func append(rows: PackedFloat32Array, box: AABB) -> void:
	rows.append_array(PackedFloat32Array([box.position.x, box.position.y, box.position.z, box.size.x, box.size.y, box.size.z]))  # perf-lint: allow alloc once a map

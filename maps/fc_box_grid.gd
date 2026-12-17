extends RefCounted

## A uniform grid over the XZ plane that answers "which boxes could touch this region" without
## walking the whole list. A map such as dm-scarletdevilmansion carries 100+ push, 130+ hurt and
## 140+ water boxes, and every player used to test every one of them every tick; most are
## nowhere near. The grid hands back a short candidate list, and the caller runs its own exact
## test on those, so the answer is the one the linear loop gave.
##
## Indexes come back ascending and unique, the order the list holds them in, so a caller that
## takes the first match, or sums in order, sees what the linear loop saw. Stateless per query
## (no stamp array), so a threaded tick may share one grid.

## Cell edge, metres.
const CELL := 8.0

var _cells: Dictionary[int, PackedInt32Array] = {}
var _count := 0


## Indexes [param boxes] into the grid; a box covers every cell its XZ extent touches.
func build(boxes: Array[AABB]) -> void:
	_cells.clear()
	_count = boxes.size()
	for i in range(_count):
		var b := boxes[i].abs()
		var x0 := _cell(b.position.x)
		var x1 := _cell(b.end.x)
		var z0 := _cell(b.position.z)
		var z1 := _cell(b.end.z)
		for cx in range(x0, x1 + 1):
			for cz in range(z0, z1 + 1):
				var k := _key(cx, cz)
				var list: PackedInt32Array = _cells.get(k, PackedInt32Array())
				list.append(i)
				_cells[k] = list


func size() -> int:
	return _count


## Fills [param out] with the indexes of every box whose cells the XZ extent of [param region]
## touches, ascending and unique. A superset of the boxes that intersect it.
func query(region: AABB, out: PackedInt32Array) -> void:
	out.clear()
	var x0 := _cell(region.position.x)
	var x1 := _cell(region.end.x)
	var z0 := _cell(region.position.z)
	var z1 := _cell(region.end.z)
	for cx in range(x0, x1 + 1):
		for cz in range(z0, z1 + 1):
			var list: PackedInt32Array = _cells.get(_key(cx, cz), PackedInt32Array())
			if not list.is_empty():
				out.append_array(list)
	if x0 != x1 or z0 != z1:
		# More than one cell: a box in several shows up several times.
		out.sort()
		var n := 0
		var last := -1
		for j in range(out.size()):
			var v := out[j]
			if v != last:
				out[n] = v
				n += 1
				last = v
		out.resize(n)


static func _cell(v: float) -> int:
	return int(floorf(v / CELL))


static func _key(cx: int, cz: int) -> int:
	return ((cx + 1048576) << 24) | (cz + 8388608)

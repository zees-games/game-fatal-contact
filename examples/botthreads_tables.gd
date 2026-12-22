extends RefCounted
## Contact tables kept and compared column by column, for headless_botthreads.

const TABLE_COLUMNS: Array[String] = ["ids", "positions", "velocities", "floats", "teams", "flags", "points", "eyes", "alive"]


static func copy_of(t: GSBotContactTable) -> GSBotContactTable:
	var copy := GSBotContactTable.new()
	for column in TABLE_COLUMNS:
		copy.set(column, t.get(column).duplicate())
	return copy


## The columns [method GSBotContactTable.digest] hashes, by name, where [param a] and [param b] first differ.
static func diff(a: GSBotContactTable, b: GSBotContactTable) -> String:
	var out := PackedStringArray()
	for column in TABLE_COLUMNS:
		var x: Variant = a.get(column)
		var y: Variant = b.get(column)
		if x != y:
			out.append("%s %s / %s" % [column, str(x).left(400), str(y).left(400)])
	return "; ".join(out)

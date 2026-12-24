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


## The first window where digests [param a] and [param b] differ, or -1.
static func first_window(a: PackedStringArray, b: PackedStringArray) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1


## Where two runs' raw windows first differ: window, entry and both entries (a bot's command, then its position).
static func first_entry_diff(a: Array, b: Array) -> String:
	for w in mini(a.size(), b.size()):
		var x: PackedStringArray = a[w]
		var y: PackedStringArray = b[w]
		for e in mini(x.size(), y.size()):
			if x[e] != y[e]:
				return "window %d entry %d: %s / %s" % [w, e, x[e], y[e]]
	return "none"

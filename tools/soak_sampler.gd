extends Node
## `--soak-every S` in tools/perf_bench.gd: every S seconds of the recorded window, what could grow with match time in THIS process (the client,
## which a sim host does not share): `SOAK_CLIENT` (nodes, orphans, objects, memory, draws, active bodies, deaths seen), `SOAK_CLASSES`
## (the `--soak-nodes N` most numerous node classes, a script's file name where it has one) and `SOAK_TREE` (nodes per subtree, depth `--soak-depth`).
## tools/soak_curve.sh --client compares the first window with the last. A Timer drives it, so the scan never runs inside `_process`.

const SimServer := preload("../game/fc_sim_server.gd")

var every := 30.0
var top := 12
var depth := 3
var say: Callable
## `--soak-orphans 1`: each sample also lists the orphan nodes (Node.print_orphan_nodes, between SOAK_ORPHANS markers).
var orphans := false
var _t0 := 0


func setup(every_sec: float, top_n: int, say_to: Callable, list_orphans := false) -> Node:
	orphans = list_orphans
	every = every_sec
	top = top_n
	say = say_to
	return self


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	var t := Timer.new()
	t.wait_time = every
	t.timeout.connect(_sample)
	add_child(t)
	t.start()
	_sample()


func _sample() -> void:
	var secs := (Time.get_ticks_msec() - _t0) / 1000
	say.call("SOAK_CLIENT t=%d memory_mb=%.1f objects=%d nodes=%d orphans=%d draws=%d bodies=%d" % [
		secs, OS.get_static_memory_usage() / 1048576.0, int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)), int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))])
	say.call("SOAK_CLASSES t=%d %s" % [secs, SimServer.node_classes_line(get_tree().root, top)])
	say.call("SOAK_TREE t=%d %s" % [secs, tree_line(get_tree().root, depth, top)])
	if orphans:
		say.call("SOAK_ORPHANS_BEGIN t=%d" % secs)
		print_orphan_nodes()
		say.call("SOAK_ORPHANS_END t=%d" % secs)


## `SOAK_TREE | /root/A/B 123, ...`: the `top` subtrees at `depth` below the root by node count (a deeper node counts for its ancestor at that depth).
static func tree_line(root: Node, depth: int, top: int) -> String:
	var counts := {}
	var stack: Array = [[root, 0, ""]]
	while not stack.is_empty():
		var it: Array = stack.pop_back()
		var n: Node = it[0]
		var key: String = it[2] if int(it[1]) > depth else "%s/%s" % [it[2], n.name]
		if int(it[1]) <= depth:
			counts[key] = int(counts.get(key, 0)) + 1
		else:
			counts[it[2]] = int(counts.get(it[2], 0)) + 1
		for c in n.get_children():
			stack.append([c, int(it[1]) + 1, key])
	var rows: Array = []
	for key: String in counts:
		rows.append([counts[key], key])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var parts := PackedStringArray()
	for i in mini(top, rows.size()):
		parts.append("%s %d" % [rows[i][1], rows[i][0]])
	return "| ".join(["", ", ".join(parts)])

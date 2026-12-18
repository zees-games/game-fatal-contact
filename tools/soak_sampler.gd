extends Node
## `--soak-every S` in tools/perf_bench.gd: every S seconds of the recorded window, what could grow with match time in THIS process (the client,
## which a sim host does not share): `SOAK_CLIENT` (nodes, orphans, objects, memory, draws, active bodies, deaths seen), `SOAK_CLASSES`
## (the `--soak-nodes N` most numerous node classes, a script's file name where it has one) and `SOAK_TREE` (nodes per subtree, depth `--soak-depth`).
## tools/soak_curve.sh --client compares the first window with the last. A Timer drives it, so the scan never runs inside `_process`.

const SimServer := preload("../game/fc_sim_server.gd")
const FcNewerApi := preload("../game/fc_newer_api.gd")

var every := 30.0
var top := 12
var depth := 3
var say: Callable
## `--soak-orphans 1`: each sample also lists the orphan nodes (Node.print_orphan_nodes, between SOAK_ORPHANS markers).
var orphans := false
## `--soak-owners N`: each sample also lists, per growth-prone class ([constant OWNED]), the N owner paths holding most of them ([method owners_lines]).
var owners := 0
var _t0 := 0


func setup(every_sec: float, top_n: int, say_to: Callable, list_orphans := false, tree_depth := 3, owner_top := 0) -> Node:
	depth = tree_depth
	owners = owner_top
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
	# Which resource grows: the object monitors and the GPU-side pools, so a climbing memory_mb names textures, buffers (meshes, ArrayMesh) or plain resources.
	say.call("SOAK_RES t=%d resources=%d tex_mb=%.1f buf_mb=%.1f vram_mb=%.1f static_peak_mb=%.1f audio_playing=%d" % [
		secs, int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, OS.get_static_memory_peak_usage() / 1048576.0,
		_playing_streams()])
	say.call("SOAK_CLASSES t=%d %s" % [secs, SimServer.node_classes_line(get_tree().root, top)])
	say.call("SOAK_TREE t=%d %s" % [secs, tree_line(get_tree().root, depth, top)])
	if owners > 0:
		for line in owners_lines(get_tree().root, owners):
			say.call("SOAK_OWNERS t=%d %s" % [secs, line])
	if orphans:
		say.call("SOAK_ORPHANS_BEGIN t=%d" % secs)
		print_orphan_nodes()
		say.call("SOAK_ORPHANS_END t=%d" % secs)


## Audio players currently playing under the root (a 3D or 2D one that never stops would be a leak the node count shows only as a class).
func _playing_streams() -> int:
	var n := 0
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if (node is AudioStreamPlayer3D or node is AudioStreamPlayer or node is AudioStreamPlayer2D) and node.get("playing"):
			n += 1
		stack.append_array(node.get_children())
	return n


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


## Classes (or script file names) whose owner paths `--soak-owners` lists: the ones that carry video memory (flash particles, lens viewports).
const OWNED: PackedStringArray = ["GPUParticles3D", "SubViewport", "gs_muzzle_flash.gd", "vfx_controller.gd"]
## Path components kept for an owner key, counted from the node's parent upward (digits in names become #).
const OWNER_PARTS := 6


## One line per class of [constant OWNED]: `CLASS total | /owner/path 12, ...` with the [param top] owner paths by count.
static func owners_lines(root: Node, top: int) -> PackedStringArray:
	var counts := {}
	var totals := {}
	var view_mb := {}
	var view_mb_total := 0.0
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var kind := _owned_class(n)
		if kind != "":
			var parts := PackedStringArray()
			var up: Node = n.get_parent()
			while up != null and parts.size() < OWNER_PARTS:
				parts.append(_normal_name(up.name))
				up = up.get_parent()
			parts.reverse()
			var key := "%s|/%s" % [kind, "/".join(parts)]
			counts[key] = int(counts.get(key, 0)) + 1
			totals[kind] = int(totals.get(kind, 0)) + 1
			if n is SubViewport:
				var view := n as SubViewport
				# Measured with tools/viewport_mem.sh (RD, 1080p): about 20 bytes a pixel per MSAA sample (colour, depth and the 3D buffers),
				# more again when the view's environment has glow, SSAO or SSR.
				var samples: int = [1, 2, 4, 8][clampi(int(view.msaa_3d), 0, 3)]
				var mb: float = float(view.size.x * view.size.y) * 20.0 * float(samples) / 1048576.0
				view_mb[key] = float(view_mb.get(key, 0.0)) + mb
				view_mb_total += mb
		stack.append_array(n.get_children())
	var out := PackedStringArray()
	for kind in OWNED:
		var rows: Array = []
		for key: String in counts:
			if key.begins_with(kind + "|"):
				rows.append([counts[key], key.substr(kind.length() + 1)])
		rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
		var parts := PackedStringArray()
		for i in mini(top, rows.size()):
			parts.append("%s %d" % [rows[i][1], rows[i][0]])
		out.append("%s %d | %s" % [kind, int(totals.get(kind, 0)), ", ".join(parts)])
	# The texture memory the viewports hold (render targets count in tex_mb): by owner, so a tex_mb climb says whose.
	var mbs: Array = []
	for key: String in view_mb:
		mbs.append([view_mb[key], key.substr("SubViewport|".length())])
	mbs.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var mb_parts := PackedStringArray()
	for i in mini(top, mbs.size()):
		mb_parts.append("%s %.1f" % [mbs[i][1], mbs[i][0]])
	out.append("SubViewportMB %.1f | %s" % [view_mb_total, ", ".join(mb_parts)])
	# Overlay ports holding a full-size target now (fc_weapons 70+; -1 when this build lacks the count).
	var port_script: Script = FcNewerApi.script_of(&"AwViewOverlay")
	var ports := int(port_script.call(&"full_port_count")) if port_script != null and GSAddonApi.build_level("fc_weapons") >= 70 else -1
	out.append("OverlayFullPorts %d" % ports)
	return out


static func _owned_class(n: Node) -> String:
	var script: Script = n.get_script()
	if script != null:
		var file: String = script.resource_path.get_file()
		if OWNED.has(file):
			return file
	var cls := n.get_class()
	return cls if OWNED.has(cls) else ""


static func _normal_name(node_name: StringName) -> String:
	var out := ""
	for ch in String(node_name):
		out += "#" if ch >= "0" and ch <= "9" else ch
	return out

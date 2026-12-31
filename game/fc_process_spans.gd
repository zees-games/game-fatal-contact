extends GSSimFcProcessSpans

const FcFrameProbe := preload("fc_frame_probe.gd")

## Splits a recorded frame's process phase into spans the dot profiler's tree can place, so "process scripts (no span)" names where it went. While
## [member GSFrameCost.trace] is on: - `arena.pf_head`: from SceneTree.process_frame to the first node's `_process` (message queue, transforms). -
## `arena.pf_nodes`: from the first node's `_process` to the last one's.

## This node's process_priority; its last child runs at the negative of it.
const EDGE := -1000000

## Depth from the root to put split markers down to; 0 is off. From `--pf_split N`.
var split_depth := 0
## Most markers to put in; 0 is no cap. From `--pf_split_max M`.
var split_max := 0
## Splits pf_tail_msgq by the marker that queued each deferred call. From `--pf_msgq 1`.
var msgq_split := false

var _cost: GDScript = GSFrameCost
var _added := {}

## The probe with `--pf_msgq 1` on, for [method mq_here]; null otherwise.
static var _mq_probe: Node = null


func _init() -> void:
	name = "ProcessSpans"
	process_priority = EDGE
	process_mode = Node.PROCESS_MODE_ALWAYS
	var tail := _Last.new()
	tail.name = "Last"
	tail.process_priority = -EDGE
	tail.process_mode = Node.PROCESS_MODE_ALWAYS
	tail.first = self
	add_child(tail)


func _ready() -> void:
	var text := FcFrameProbe.launch_value("pf_split")
	if text.is_valid_int():
		split_depth = clampi(text.to_int(), 0, 8)
	var max_text := FcFrameProbe.launch_value("pf_split_max")
	if max_text.is_valid_int():
		split_max = maxi(max_text.to_int(), 0)
	msgq_split = split_depth > 0 and FcFrameProbe.launch_value("pf_msgq") == "1"
	if msgq_split:
		_mq_probe = self


## Bills the deferred calls queued from here on, until the next mark, to [param span_name]
## (`--pf_msgq 1` only; one null check otherwise). For splitting one `_process` by step.
static func mq_here(span_name: StringName) -> void:
	if _mq_probe != null:
		_mq_probe.call_deferred(&"mq_mark", span_name)


func _put_markers() -> void:
	var count := [0]
	_mark_under(get_tree().root, 1, count)
	var info := {"depth": split_depth, "markers": count[0], "max": split_max}
	if split_max > 0 and count[0] >= split_max:
		GSLog.error(FcFrameProbe.CHANNEL, "process split hit --pf_split_max: nodes after the last marker are billed to its span", info)
	else:
		GSLog.info(FcFrameProbe.CHANNEL, "process split markers", info)
	# The census of what the engine walks each frame, once, 15 s on (the bots have joined and the bodies are built).
	get_tree().create_timer(15.0).timeout.connect(census)
	# And which kinds of node are made while the match runs (each one an add, a ready and a free later).
	get_tree().create_timer(10.0).timeout.connect(func() -> void: get_tree().node_added.connect(_count_added))


## Logs, per script file or class, how many nodes are in the tree and how many of them run `_process` or `_physics_process`
## (a `PfCensus` line each, the biggest first), plus the skeletons with their bone counts. Diagnostic: `--pf_split N` only.
func census() -> void:
	if get_tree().node_added.is_connected(_count_added):
		get_tree().node_added.disconnect(_count_added)
	var made := _added.keys()
	made.sort_custom(func(a: String, b: String) -> bool: return _added[a] > _added[b])
	for key in made.slice(0, 20):
		GSLog.info(FcFrameProbe.CHANNEL, "PfCensus added", {"kind": key, "nodes": _added[key], "seconds": 5})
	var rows := {}
	# Skeletons, bones, visible skeletons, running Timers, playing mixers, emitting particles.
	var skeletons := [0, 0, 0, 0, 0, 0]
	_census_walk(get_tree().root, rows, skeletons)
	var keys := rows.keys()
	keys.sort_custom(func(a: String, b: String) -> bool: return rows[a][1] + rows[a][2] > rows[b][1] + rows[b][2] or (rows[a][1] + rows[a][2] == rows[b][1] + rows[b][2] and rows[a][0] > rows[b][0]))
	for key in keys.slice(0, 40):
		GSLog.info(FcFrameProbe.CHANNEL, "PfCensus", {"kind": key, "nodes": rows[key][0], "process": rows[key][1], "physics": rows[key][2]})
	GSLog.info(FcFrameProbe.CHANNEL, "PfCensus skeletons", {"skeletons": skeletons[0], "bones": skeletons[1], "visible": skeletons[2]})
	GSLog.info(FcFrameProbe.CHANNEL, "PfCensus engine", {"tweens": get_tree().get_processed_tweens().size(), "timers": skeletons[3],
		"mixers": skeletons[4], "particles": skeletons[5], "nodes": get_tree().get_node_count()})


func _count_added(n: Node) -> void:
	var key := _kind(n)
	_added[key] = int(_added.get(key, 0)) + 1


func _census_walk(n: Node, rows: Dictionary, skeletons: Array) -> void:
	var key := _kind(n)
	if not rows.has(key):
		rows[key] = [0, 0, 0]
	var row: Array = rows[key]
	row[0] += 1
	if n.is_processing():
		row[1] += 1
	if n.is_physics_processing():
		row[2] += 1
	var skeleton := n as Skeleton3D
	if skeleton != null:
		skeletons[0] += 1
		skeletons[1] += skeleton.get_bone_count()
		if skeleton.is_visible_in_tree():
			skeletons[2] += 1
	var timer := n as Timer
	if timer != null and not timer.is_stopped():
		skeletons[3] += 1
	var mixer := n as AnimationMixer
	if mixer != null and mixer.active and (not mixer is AnimationPlayer or (mixer as AnimationPlayer).is_playing()):
		skeletons[4] += 1
	if (n is GPUParticles3D and (n as GPUParticles3D).emitting) or (n is CPUParticles3D and (n as CPUParticles3D).emitting):
		skeletons[5] += 1
	for child in n.get_children():
		_census_walk(child, rows, skeletons)


func _mark_under(parent: Node, depth: int, count: Array) -> void:
	if depth > split_depth or parent == self:
		return
	var kids := parent.get_children()
	for child in kids:
		if split_max > 0 and count[0] >= split_max:
			return
		if child == self or child is _Mark:
			continue
		var mark := _Mark.new()
		mark.first = self
		mark.span_name = StringName("arena.pn.%s/%s" % [_kind(parent), _kind(child)])
		if msgq_split:
			mark.mq_name = StringName("arena.mq.%s/%s" % [_kind(parent), _kind(child)])
		parent.add_child(mark)
		parent.move_child(mark, child.get_index())
		count[0] += 1
		_mark_under(child, depth + 1, count)


static func _kind(n: Node) -> String:
	var script := n.get_script() as Script
	if script != null and not script.resource_path.is_empty():
		return script.resource_path.get_file().get_basename()
	return n.get_class()


class _Mark extends GSSimFcProcessEdge:
	var first: Node = null
	var span_name := &""
	var mq_name := &""
	var last := false

	func _init() -> void:
		name = "PfMark"
		process_mode = Node.PROCESS_MODE_ALWAYS


class _Last extends GSSimFcProcessEdge:
	var first: Node = null
	var last := true

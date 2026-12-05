extends Node

const FcFrameProbe := preload("fc_frame_probe.gd")

## Splits a recorded frame's process phase into spans the dot profiler's tree can place, so "process scripts (no span)" names where it went. While [member GSFrameCost.trace] is on: - `arena.pf_head`: from SceneTree.process_frame to the first node's `_process` (message queue, transforms). - `arena.pf_nodes`: from the first node's `_process` to the last one's. Every timed section (`arena.present`, `arena.audio`, ...) nests inside it, so its self time is the nodes nobody times: other `_process` scripts and
## the engine's internal process (AnimationMixer/AnimationTree, particles, ...). - `arena.pf_tail`: from the last node's `_process` to RenderingServer.frame_pre_draw: deferred calls (skeleton updates), transform notifications, timers, tweens and the engine work before the draw. This node runs first by process_priority and its child last; outside a trace each pays a call and a test a frame. `--pf_split N` (a bench's `-- --pf_split 3`) splits `arena.pf_nodes` further for one recording: a marker node goes
## before each node down to depth N from the root, and each marker opens a span `arena.pn.<parent kind>/<kind>` that the next marker closes. Kinds are script file or class names, so 31 players' nodes sum into one row. Diagnostic only: the markers stay until the scene changes.
## `--pf_split_max M` caps the markers (0, the default, is no cap). A cap that is hit is logged as an error: every node after the
## last marker is then billed to that marker's span, which reads as a fake cost there.
## With `--pf_split` on, `arena.pf_tail` gets two probes inside it: `arena.pf_tail_msgq` from the last node to a call deferred
## from it (the deferred calls queued during the process phase: skeleton and other dirty-flag updates), then `arena.pf_tail_timers`
## to a zero SceneTreeTimer's timeout (queue_free deletions and timers). The rest of pf_tail is tweens, transform notifications and
## the engine's servers before the draw.
## `--pf_msgq 1` (with `--pf_split`) splits `arena.pf_tail_msgq` by who queued each deferred call: every marker also queues a
## call when it runs, and the queue runs in the order it was filled, so the deferred calls the nodes after a marker queued
## (a Skeleton3D's pose update, a `call_deferred`, a `set_deferred`) run between its call and the next one's. Each lands in
## `arena.mq.<parent kind>/<kind>`, the marker's own name with `mq` for `pn`; `arena.mq.head` is the time before the first
## marker's call. Every marker's call costs about a microsecond, so read a row by its excess over the many empty ones.

## This node's process_priority; its last child runs at the negative of it.
const EDGE := -1000000

const PF_HEAD := &"arena.pf_head"
const PF_HEAD_SIGNALS := &"arena.pf_head_signals"
const PF_NODES := &"arena.pf_nodes"
const PF_TAIL := &"arena.pf_tail"
const PF_TAIL_MSGQ := &"arena.pf_tail_msgq"
const PF_TAIL_TIMERS := &"arena.pf_tail_timers"

## Depth from the root to put split markers down to; 0 is off. From `--pf_split N`.
var split_depth := 0
## Most markers to put in; 0 is no cap. From `--pf_split_max M`.
var split_max := 0
## Splits pf_tail_msgq by the marker that queued each deferred call. From `--pf_msgq 1`.
var msgq_split := false

var _frame_usec := 0
var _late_usec := 0
var _late_connected := false
var _split_done := false
var _open_name := &""
var _open_usec := 0
var _first_usec := 0
var _last_usec := 0
var _msgq_usec := 0
var _on_msgq := Callable()
var _on_timers := Callable()
var _mq_name := &""
var _mq_usec := 0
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
	_on_msgq = _tail_msgq
	_on_timers = _tail_timers


func _enter_tree() -> void:
	var _a := get_tree().process_frame.connect(_on_process_frame)
	# Connected before the profiler starts recording, so this runs ahead of its own frame_pre_draw stamp.
	var _b := RenderingServer.frame_pre_draw.connect(_on_pre_draw)


func _exit_tree() -> void:
	get_tree().process_frame.disconnect(_on_process_frame)
	if _late_connected:
		get_tree().process_frame.disconnect(_on_process_frame_late)
	RenderingServer.frame_pre_draw.disconnect(_on_pre_draw)


func _on_process_frame() -> void:
	_frame_usec = Time.get_ticks_usec() if GSFrameCost.trace else 0
	_late_usec = 0


## Connected once the trace is on, so after every other `process_frame` handler: the time from the first handler to
## this one is the handlers and resumed coroutines, the time from here to the first `_process` is the message queue.
func _on_process_frame_late() -> void:
	_late_usec = Time.get_ticks_usec() if GSFrameCost.trace else 0


func _connect_late() -> void:
	_late_connected = true
	if not get_tree().process_frame.is_connected(_on_process_frame_late):
		var _c := get_tree().process_frame.connect(_on_process_frame_late)


func _process(_delta: float) -> void:
	if not GSFrameCost.trace:
		_first_usec = 0
		return
	var now := Time.get_ticks_usec()
	if not _late_connected:
		_connect_late()
	if _frame_usec > 0:
		GSFrameCost.span(PF_HEAD, _frame_usec, now - _frame_usec)
		if _late_usec > _frame_usec:
			GSFrameCost.span(PF_HEAD_SIGNALS, _frame_usec, _late_usec - _frame_usec)
	_first_usec = now
	if msgq_split:
		call_deferred(&"mq_mark", &"arena.mq.head")
	if split_depth > 0 and not _split_done:
		_split_done = true
		_put_markers.call_deferred()


func reach_last() -> void:
	if not GSFrameCost.trace:
		_last_usec = 0
		return
	var now := Time.get_ticks_usec()
	_close_split(now)
	if _first_usec > 0:
		GSFrameCost.span(PF_NODES, _first_usec, now - _first_usec)
	_last_usec = now
	_msgq_usec = 0
	if split_depth > 0:
		_on_msgq.call_deferred()
		var _c := get_tree().create_timer(0.0, true, false, false).timeout.connect(_on_timers)


func _tail_msgq() -> void:
	if _last_usec <= 0:
		return
	var now := Time.get_ticks_usec()
	_close_mq(now)
	GSFrameCost.span(PF_TAIL_MSGQ, _last_usec, now - _last_usec)
	_msgq_usec = now


## From a marker's deferred call (`--pf_msgq 1`): closes the open queue span and opens [param span_name].
func mq_mark(span_name: StringName) -> void:
	if _last_usec <= 0:
		_mq_usec = 0
		return
	var now := Time.get_ticks_usec()
	_close_mq(now)
	_mq_name = span_name
	_mq_usec = now


## Bills the deferred calls queued from here on, until the next mark, to [param span_name]
## (`--pf_msgq 1` only; one null check otherwise). For splitting one `_process` by step.
static func mq_here(span_name: StringName) -> void:
	if _mq_probe != null:
		_mq_probe.call_deferred(&"mq_mark", span_name)


func _close_mq(now: int) -> void:
	if _mq_usec > 0:
		GSFrameCost.span(_mq_name, _mq_usec, now - _mq_usec)
	_mq_usec = 0


func _tail_timers() -> void:
	if _msgq_usec <= 0:
		return
	var now := Time.get_ticks_usec()
	GSFrameCost.span(PF_TAIL_TIMERS, _msgq_usec, now - _msgq_usec)
	_msgq_usec = 0


## From a split marker: closes the open split span and opens [param span_name].
func split_mark(span_name: StringName) -> void:
	if not GSFrameCost.trace:
		return
	var now := Time.get_ticks_usec()
	_close_split(now)
	_open_name = span_name
	_open_usec = now


func _close_split(now: int) -> void:
	if _open_usec > 0:
		GSFrameCost.span(_open_name, _open_usec, now - _open_usec)
	_open_usec = 0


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


func _on_pre_draw() -> void:
	if _last_usec <= 0 or not GSFrameCost.trace:
		return
	# A microsecond short: a span ending past the profiler's own pre-draw stamp would sit beside the process
	# phase instead of inside it.
	var now := Time.get_ticks_usec() - 1
	if now > _last_usec:
		GSFrameCost.span(PF_TAIL, _last_usec, now - _last_usec)
	_last_usec = 0


class _Mark extends Node:
	var first: Node = null
	var span_name := &""
	var mq_name := &""

	func _init() -> void:
		name = "PfMark"
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _process(_delta: float) -> void:
		first.call(&"split_mark", span_name)
		if not mq_name.is_empty() and GSFrameCost.trace:
			first.call_deferred(&"mq_mark", mq_name)


class _Last extends Node:
	var first: Node = null

	func _process(_delta: float) -> void:
		first.call(&"reach_last")

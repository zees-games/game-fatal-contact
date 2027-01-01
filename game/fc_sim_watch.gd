extends Node

const FcNativePhases := preload("fc_native_phases.gd")

## Starts the sim host's server process and keeps an eye on it ([code]fc_sim_host.gd[/code]): what it writes to stderr goes to a file beside its log,
## and a server that dies, or stays silent after the link was lost, is named in this process's log with its exit code. See docs/sim-thread.md.

const CHANNEL := "arena.sim_host"
const LOOK_SEC := 1.0
## How long a server may still run after the link to it was lost before it counts as hung: it quits on its own after `FcSimServer.GONE_SEC` (5) alone.
const HUNG_SEC := 10.0
## How long the reader sleeps when both pipes are empty. Windows gives a pipe 4096 bytes, and a full one stops the server where it prints.
const IDLE_MSEC := 10
## The nap while the child is still talking, and how long after its last bytes it counts as talking: a Windows pipe holds
## 4 KB and a script-timing table (-d) is megabytes, so at [constant IDLE_MSEC] the server stands still until it times out.
const BUSY_MSEC := 1
const BUSY_HOLD_MSEC := 250

## What the server wrote to stderr this run.
var err_path := ""
## Why the server ended while it was still wanted; "" while nothing is wrong.
var lost := ""

var _pid := -1
var _log_path := ""
var _link_lost_msec := -1
var _link_lost_why := ""
var _wanted := true
var _reader: Thread = null
var _ending := false
var _looks: Timer = null


## Starts [param path] with [param args]; its log is [param log_path]. The process id, or -1.
# hot-script: rules starts the watch log once at launch. Per-tick work here: WRITE IT IN RUST.
func launch(path: String, args: PackedStringArray, log_path: String) -> int:
	_log_path = log_path
	err_path = log_path.get_basename() + ".stderr.log"
	# A -d child prints the whole script-timing table (tens of thousands of lines) when a recording stops, and stands still
	# until all of it is out. Through a pipe that left the server frozen past the recording, so a -d child gets no pipe.
	var made := {} if args.has("-d") else OS.execute_with_pipe(path, args, false)
	if made.is_empty():
		err_path = ""
		_pid = OS.create_process(path, args)
		return _pid
	_pid = int(made["pid"])
	_reader = Thread.new()
	var _started := _reader.start(_read.bind(made["stdio"] as FileAccess, made["stderr"] as FileAccess, err_path))
	return _pid


## From here on the server is meant to stay up until [method finish].
# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
func watch(link: Object) -> void:
	var _joined: int = link.connect(&"disconnected", _on_link_lost)
	_looks = Timer.new()
	_looks.wait_time = LOOK_SEC
	_looks.process_mode = Node.PROCESS_MODE_ALWAYS
	var _bound := _looks.timeout.connect(_look)
	add_child(_looks)
	_looks.start()


## Stops looking and closes the stderr file. The server has ended by now, or the reader would lose its last words.
# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
func finish() -> void:
	if _looks != null:
		_looks.stop()
	_ending = true
	if _reader != null:
		_reader.wait_to_finish()
	_reader = null


## The host is about to stop the server itself: a link that closes now is not a loss.
# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
func stand_down() -> void:
	_wanted = false
	if _looks != null:
		_looks.stop()


func _on_link_lost(reason: String) -> void:
	if not _wanted:
		return
	_link_lost_msec = Time.get_ticks_msec()
	_link_lost_why = reason
	GSLog.error(CHANNEL, "the link to the server was lost", {"pid": _pid, "why": reason})


# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
func _look() -> void:
	if not OS.is_process_running(_pid):
		finish()
		lost = exit_reason()
		GSLog.error(CHANNEL, "the server process ended by itself", {"pid": _pid, "why": lost})
	elif _link_lost_msec >= 0 and Time.get_ticks_msec() - _link_lost_msec > int(HUNG_SEC * 1000.0):
		# Whether the server hangs or runs on without this client cannot be told from here: its own log says which.
		# OS.kill reaps the process, so there is no exit code to read and nothing more to look at.
		var _killed := OS.kill(_pid)
		finish()
		lost = "the link was lost (%s) and the server was still running %d s later; log %s" % [_link_lost_why, int(HUNG_SEC), _log_path]
		GSLog.error(CHANNEL, "the server process outlived its link and is ended", {"pid": _pid, "why": lost})


## Why the server ended: its exit code, the last error lines of its log and the end of its stderr.
# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
func exit_reason() -> String:
	var code := OS.get_process_exit_code(_pid)
	var parts := PackedStringArray(["exit %d (0x%X)" % [code, code & 0xFFFFFFFF]])
	var text := FileAccess.get_file_as_string(_log_path)
	if text == "":
		parts.append("no log at %s" % _log_path)
	else:
		var errors := PackedStringArray()
		for line in text.split("\n", false):
			if line.begins_with("ERROR") or line.begins_with("SCRIPT ERROR") or line.contains("Parse Error"):
				errors.append(line.strip_edges())
		parts.append_array(_last(errors) if not errors.is_empty() else _last(text.strip_edges().split("\n", false)))
		parts.append("log %s" % _log_path)
	var said := FileAccess.get_file_as_string(err_path) if err_path != "" else ""
	if said != "":
		parts.append("stderr: %s" % " | ".join(_last(said.strip_edges().split("\n", false))))
		parts.append("stderr log %s" % err_path)
	return "; ".join(parts)


# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
static func _last(lines: PackedStringArray) -> PackedStringArray:
	return lines.slice(maxi(lines.size() - 3, 0))


## The reader thread: stderr to [param path], and stdout away (the server's own log has it). A thread, because a map load holds the main one for seconds.
## Out of an export both are printed here too, as they were when the server shared this process's terminal: suites and benches read them.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _read(out_pipe: FileAccess, err_pipe: FileAccess, path: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	var echo := not OS.has_feature("template")
	var out_rest := PackedByteArray()
	var err_rest := PackedByteArray()
	var busy_until := 0
	while true:
		var last := _ending
		var said := _take(err_pipe)
		if not said.is_empty() and file != null:
			var _stored := file.store_buffer(said)
			file.flush()
		var told := _take(out_pipe)
		if echo:
			err_rest = _echo(err_rest + said, true)
			out_rest = _echo(out_rest + told, false)
		if said.is_empty() and told.is_empty():
			if last:
				return
			OS.delay_msec(BUSY_MSEC if Time.get_ticks_msec() < busy_until else IDLE_MSEC)
		else:
			busy_until = Time.get_ticks_msec() + BUSY_HOLD_MSEC


# hot-script: rules starts the watch log once at launch. Per-tick work here: WRITE IT IN RUST.
static func _take(pipe: FileAccess) -> PackedByteArray:
	var waiting := pipe.get_length()
	return pipe.get_buffer(waiting) if waiting > 0 else PackedByteArray()


## Prints the whole lines of [param bytes] and gives back the rest.
# hot-script: rules starts the watch log once at launch. Per-tick work here: WRITE IT IN RUST.
static func _echo(bytes: PackedByteArray, is_error: bool) -> PackedByteArray:
	var end := bytes.rfind(10)
	if end < 0:
		return bytes
	var text := bytes.slice(0, end).get_string_from_utf8()
	if is_error:
		printerr(text)
	else:
		print(text)  # check-logging: allow print (the server's own lines, outside an export only)
	return bytes.slice(end + 1)


# hot-script: runs once, at server exit
## The server's last lines, then the quit: the line its suite looks for, and the native call counts.
static func quit_server(tree: SceneTree, why: String) -> void:
	print("SIM_HOST_STOPPED ", why)  # check-logging: allow print (once, at exit) # perf-lint: allow string_build once, at exit
	FcNativePhases.print_calls_once()
	var _bound := tree.root.tree_exited.connect(_end_process)
	tree.quit(0)


# hot-script: runs once, at server exit
## Every node has left the tree and closed its files, so the process ends here: the engine would spend another 1.4 s freeing
## each script one by one, longer than the host waits. The error line is what makes the engine flush its log file first.
static func _end_process() -> void:
	printerr("SIM_HOST_ENDED")
	var _ended := OS.kill(OS.get_process_id())

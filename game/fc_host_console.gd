extends Node
## The solo client talking to its own server process (FcSimHost): console lines out as
## `Ask.HOST`, the answers back ([FcSimOwner] on the far end). What solo did in this process
## -- bots, difficulty, cheats, the map and the mode -- is asked for here instead.

const FcEvents := preload("fc_events.gd")
const FcHostWire := preload("fc_host_wire.gd")
const FcLaunchCommands := preload("fc_launch_commands.gd")
const FcHostSource := preload("fc_host_source.gd")
const CHANNEL := "arena.host_console"
## Silence, not total time: a reply line or the server's keep-alive (an empty line, [FcSimOwner]'s
## `host_change` sends one every few seconds while it builds) starts it again, so a map that takes a
## minute to load is not "did not answer"; a server that died says nothing and is answered for.
const ANSWER_SEC := 30.0

signal answered(seq: int, good: bool, text: String)

var bridge: Node = null
var console: GSConsoleController = null
var local: Object = null
## Claims whatever no local command did, so `bot_quota 8` typed solo reaches the server process.
var source := FcHostSource.new("solo server")

## [constant ANSWER_SEC] unless a check wants it shorter.
var answer_sec := ANSWER_SEC
var _seq := 0
var _open: Dictionary = {}


func attach(with_bridge: Node, with_console: GSConsoleController, local_console: Object) -> void:
	bridge = with_bridge
	console = with_console
	local = local_console
	bridge.host_replied.connect(_on_replied)
	source.send_fn = func(line: String) -> void:  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
		var _answer: GSResult = await ask(line, true)
	if console != null:
		console.add_source(source)
	var names: GSResult = await ask("host_names")
	if names.ok:
		source.learn_words(str(names.value).replace("\n", " ").split(" ", false))


## Sends one line and waits for its answer: the text on success, the server's refusal otherwise.
## [param echo] prints each answered line in the console as it comes.
# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
func ask(line: String, echo: bool = false) -> GSResult:
	_seq = (_seq + 1) % (1 << FcHostWire.SEQ_BITS)
	var seq := _seq
	# An Array: a packed array read out of a Dictionary is a copy, and the lines would be lost.
	_open[seq] = {"echo": echo, "lines": [], "heard": Time.get_ticks_msec()}
	bridge.send_request(FcEvents.Ask.HOST, FcHostWire.write_line(seq, line))
	_watch(seq, line, answer_sec)
	while true:
		var got: Array = await answered
		if int(got[0]) == seq:
			return GSResult.success(got[2]) if bool(got[1]) else GSResult.fail(GSError.CODE_STATE, str(got[2]))
	return GSResult.fail(GSError.CODE_STATE, "unreachable")


## True for a name this console or the server process answers: what a `+name value` launch line waits for.
func claims(command: String) -> bool:
	return (local != null and bool(local.call(&"claims", command))) or source.names().has(command.to_lower())


# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
func execute(line: String) -> GSResult:
	if local != null and bool(local.call(&"claims", line.get_slice(" ", 0))):
		return local.call(&"execute", line)
	return source.execute(line)


## The `+name value` lines of a solo launch, each run once somebody knows its name.
func run_launch_commands(args: PackedStringArray) -> void:
	var lines := FcLaunchCommands.parse(args)
	if lines.is_empty():
		return
	var runner := FcLaunchCommands.new()
	runner.name = "LaunchCommands"
	add_child(runner)
	var _waiting := runner.start(self, lines)


## Answers [param seq] for the server once it has been silent [member answer_sec]; a line heard meanwhile
## moves the deadline.
# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
func _watch(seq: int, line: String, after_sec: float) -> void:
	get_tree().create_timer(after_sec).timeout.connect(_expire.bind(seq, line))


# hot-script: rules for launch, debug traces and host tools. Per-tick work here: WRITE IT IN RUST.
func _expire(seq: int, line: String) -> void:
	# A frame that stalled (this process building a map) leaves the server's lines unread in the link
	# until the next poll: they are read before the silence is judged.
	for _frame in range(2):
		await get_tree().process_frame
	if not _open.has(seq):
		return
	var quiet := float(Time.get_ticks_msec() - int((_open[seq] as Dictionary)["heard"])) / 1000.0
	if quiet + 0.05 < answer_sec:
		_watch(seq, line, answer_sec - quiet)
		return
	_on_replied(seq, true, false, "The solo server did not answer '%s'." % line)


func _on_replied(seq: int, done: bool, good: bool, text: String) -> void:
	if not _open.has(seq):
		return
	var entry: Dictionary = _open[seq]
	entry["heard"] = Time.get_ticks_msec()
	if not done and text == "":
		return
	if text != "" and bool(entry["echo"]) and console != null:
		console.print_line(text, GSConsoleBuffer.Level.INFO if good else GSConsoleBuffer.Level.ERROR)
	if not done:
		(entry["lines"] as Array).append(text)
		return
	var _gone := _open.erase(seq)
	answered.emit(seq, good, text if text != "" else "\n".join(PackedStringArray(entry["lines"] as Array)))

extends Node

## Measurement wrapper (not part of the game): runs the client-less FcSimServer (the dedicated server game, same FcModule)
## and, after a warm-up, samples per physics frame the gs-net server counters and the FcFrameProbe sections into
## per-tick distributions, plus /proc/self CPU and RSS over the whole window. Prints DEDPROBE lines, then quits.

const FcSimServer := preload("res://game/fc_sim_server.gd")
const FcFrameProbe := preload("res://game/fc_frame_probe.gd")

var _srv: Node = null
var _warm := 20.0
var _window := 60.0
var _ready_at := -1.0
var _start_at := -1.0
var _last_net: Dictionary = {}
var _last_sec: Dictionary = {}
var _samples: Dictionary = {}
var _sec_samples: Dictionary = {}
var _cpu0 := -1
var _cpu_t0 := 0
var _ticks0 := 0
var _ticks_last := 0
var _done := false


func _matrix(args: PackedStringArray, spec: String) -> void:
	## Parent mode: one child process per "bots:sections:run" entry, so a whole matrix is one exclusive box job.
	var base: Array[String] = ["--headless", "--"]
	var k := 0
	while k < args.size():
		if args[k] == "--probe_matrix":
			k += 2
			continue
		base.append(args[k])
		k += 1
	for entry in spec.split(","):
		var f := entry.split(":")
		var argv := base.duplicate()
		argv.append_array(["--bots", f[0], "--sim_sections", f[1]])
		var out: Array = []
		var t0 := Time.get_ticks_msec()
		var rc := OS.execute(OS.get_executable_path(), argv, out, true)
		print("DEDMATRIX_BEGIN bots=%s sections=%s run=%s rc=%d wall_s=%d" % [f[0], f[1], f[2], rc, (Time.get_ticks_msec() - t0) / 1000])
		var la: Array = []
		OS.execute("cat", ["/proc/loadavg"], la)
		var uptime := str(la[0]).strip_edges()
		print("DEDMATRIX_LOAD loadavg_after=%s" % uptime)
		for line in str(out[0]).split("\n"):
			if line.begins_with("DEDPROBE") or line.contains("gs-sim: native") or line.begins_with("SIM_HOST tick rate"):
				print(line)
		print("DEDMATRIX_END")
	get_tree().quit(0)


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for k in args.size() - 1:
		if args[k] == "--probe_matrix":
			_matrix(args, args[k + 1])
			return
	for k in args.size() - 1:
		if args[k] == "--probe_warm":
			_warm = float(args[k + 1])
		elif args[k] == "--probe_secs":
			_window = float(args[k + 1])
	# The shipped dedicated server keeps one fixed rate (sv_tickrate_tiers off): no solo auto-drop to 33 Hz at 64 players.
	OS.set_environment("ARENA_SOLO_TICK_TIERS", "players<=128:66")
	_srv = FcSimServer.new()
	_srv.name = "SimServer"
	add_child(_srv)


static func _proc_text(name: String) -> String:
	## procfs reports size 0, so FileAccess reads it empty: go through cat.
	var out: Array = []
	OS.execute("cat", ["/proc/%d/%s" % [OS.get_process_id(), name]], out)
	return str(out[0]) if out.size() > 0 else ""


static func _cpu_ticks() -> int:
	var text := _proc_text("stat")
	if text.is_empty():
		return -1
	var rest := text.substr(text.rfind(")") + 2).split(" ")
	return int(rest[11]) + int(rest[12])


static func _status_kb(key: String) -> int:
	for line in _proc_text("status").split("\n"):
		if line.begins_with(key + ":"):
			return int(line.substr(key.length() + 1).strip_edges().split(" ")[0])
	return -1


func _add(into: Dictionary, key: StringName, v: float) -> void:
	var a: PackedFloat32Array = into.get(key, PackedFloat32Array())
	a.append(v)
	into[key] = a


## Reads the CPU clock at the window's start. Deferred: it runs `cat`, which must not count into a tick's sample.
func _open_window() -> void:
	_cpu0 = _cpu_ticks()
	_cpu_t0 = Time.get_ticks_usec()
	print("DEDPROBE window start after %.1f s warm-up" % _warm)


func _physics_process(_delta: float) -> void:
	if _done:
		return
	var module: Object = _srv.get("_module")
	if module == null:
		return
	var net: Object = module.get("net")
	if net == null:
		return
	var now := Time.get_ticks_usec() / 1.0e6
	if _ready_at < 0.0:
		_ready_at = now
	var warming := now - _ready_at < _warm
	var d: Dictionary = net.perf_counters()
	var ticks := int(d[&"server_ticks"]) - int(_last_net.get(&"server_ticks", d[&"server_ticks"]))
	if not warming and _start_at < 0.0:
		_start_at = now
		_ticks0 = int(d[&"server_ticks"])
		_open_window.call_deferred()
	if not warming and ticks > 0:
		for key: String in ["server_sim_usec", "server_send_usec", "server_input_usec", "server_check_usec", "server_history_usec"]:
			_add(_samples, key.trim_suffix("_usec"), (int(d.get(StringName(key), 0)) - int(_last_net.get(StringName(key), 0))) / 1000.0 / ticks)
		var secs: Dictionary = FcFrameProbe._sections
		for key: StringName in secs:
			var row: PackedInt64Array = secs[key]
			var prev: int = _last_sec.get(key, 0)
			var spent := row[0] - prev if row[0] >= prev else row[0]
			_add(_sec_samples, key, spent / 1000.0 / ticks)
		_ticks_last = int(d[&"server_ticks"])
	for key: StringName in FcFrameProbe._sections:
		_last_sec[key] = (FcFrameProbe._sections[key] as PackedInt64Array)[0]
	_last_net = d
	if _start_at > 0.0 and now - _start_at >= _window:
		_done = true
		_finish.call_deferred()


func _pct(a: PackedFloat32Array, q: float) -> float:
	var s := a.duplicate()
	s.sort()
	return s[clampi(int(q * (s.size() - 1)), 0, s.size() - 1)]


func _finish() -> void:
	var wall := (Time.get_ticks_usec() - _cpu_t0) / 1.0e6
	var cpu_s := (_cpu_ticks() - _cpu0) / 100.0
	var ticks := _ticks_last - _ticks0
	print("DEDPROBE cpu_s=%.2f wall_s=%.2f cpu_pct=%.1f ticks=%d held_hz=%.2f rate=%d rss_kb=%d hwm_kb=%d" % [
		cpu_s, wall, cpu_s / wall * 100.0, ticks, ticks / wall, Engine.physics_ticks_per_second, _status_kb("VmRSS"), _status_kb("VmHWM")])
	for key: StringName in _sec_samples:
		_samples[StringName("sec:" + String(key))] = _sec_samples[key]
	var keys: Array[String] = []
	for key: StringName in _samples:
		keys.append(String(key))
	keys.sort()
	for key: String in keys:
		var a: PackedFloat32Array = _samples[StringName(key)]
		var sum := 0.0
		for v in a:
			sum += v
		print("DEDPROBE_SAMPLE %s p50=%.3f p95=%.3f mean=%.3f max=%.3f n=%d" % [key, _pct(a, 0.5), _pct(a, 0.95), sum / a.size(), _pct(a, 1.0), a.size()])
	get_tree().quit(0)

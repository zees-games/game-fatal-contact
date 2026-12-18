extends RefCounted

const FcNativesStamp := preload("fc_natives_stamp.gd")

## What the sim server child says about itself at boot, so the owner's Windows log (the child's own `sim_server.log`) answers three
## questions without a second run: which gs-sim library is loaded, whether its process-QoS call exists and what it set, and which
## priority class the child really holds (the parent's AboveNormal bump is a fire-and-forget PowerShell nobody verifies).
## All lines start with `SIM_HOST_BOOT`.


## The gs-sim library line: the release tag the build was stamped with ("unknown" when none reached the pack), whether the loaded
## `GSSimTimer` has `apply_process_qos` (added in gs-sim v0.2.48), the `--sim_process_qos` mode, and the library files found.
static func library_line(tag: String, has_timer: bool, has_qos: bool, qos_mode: int, files: PackedStringArray) -> String:
	return "SIM_HOST_BOOT gs-sim tag=%s GSSimTimer=%s apply_process_qos=%s mode=%d%s | lib %s" % [
		tag, "yes" if has_timer else "no", "yes" if has_qos else "NO (library older than v0.2.48, or not the stamped build)",
		qos_mode, "" if qos_mode > 0 or not has_qos else " (off by flag)", ", ".join(files) if not files.is_empty() else "no gs_sim library file found"]


## The line for what `apply_process_qos` said ([param boot] is its text, "" when it did not run).
static func qos_line(boot: String, has_qos: bool, qos_mode: int) -> String:
	if boot != "":
		return "SIM_HOST_BOOT process qos: %s" % boot
	if qos_mode <= 0:
		return "SIM_HOST_BOOT process qos: off (--sim_process_qos 0)"
	return "SIM_HOST_BOOT process qos: not applied (%s)" % ("the call returned no line" if has_qos else "no GSSimTimer.apply_process_qos in the loaded gs-sim")


## The gs-sim library files beside the executable and under the project's addon folder, as "name size mtime".
static func library_files() -> PackedStringArray:
	var out := PackedStringArray()
	var dirs: Array[String] = [OS.get_executable_path().get_base_dir(), ProjectSettings.globalize_path("res://addons/gs_sim/bin")]
	for dir: String in dirs:
		for sub: String in ["", "/windows-x86_64", "/linux-x86_64"]:
			var d := DirAccess.open(dir + sub)
			if d == null:
				continue
			for f in d.get_files():
				if f.to_lower().contains("gs_sim") and (f.ends_with(".dll") or f.ends_with(".so") or f.ends_with(".dylib")):
					var path := (dir + sub).path_join(f)
					out.append("%s %d bytes %s" % [f, FileAccess.get_size(path), Time.get_datetime_string_from_unix_time(FileAccess.get_modified_time(path))])
	return out


## The boot lines, ready to print.
static func boot_lines(boot: String, qos_mode: int) -> PackedStringArray:
	var has_timer := ClassDB.class_exists(&"GSSimTimer")
	var has_qos := has_timer and ClassDB.class_has_method(&"GSSimTimer", &"apply_process_qos")
	return PackedStringArray([library_line(FcNativesStamp.tag(), has_timer, has_qos, qos_mode, library_files()), qos_line(boot, has_qos, qos_mode)])


## The PowerShell command that writes this process's priority class and CPU seconds to [param out_path], or "" off Windows.
static func priority_probe_command(pid: int, out_path: String, os_name: String) -> String:
	if os_name != "Windows" or pid <= 0:
		return ""
	return "$p = Get-Process -Id %d; \"class=$($p.PriorityClass) cpu_sec=$([math]::Round($p.TotalProcessorTime.TotalSeconds, 1)) threads=$($p.Threads.Count)\" | Out-File -Encoding ascii -FilePath '%s'" % [pid, out_path]


## `SIM_HOST_BOOT priority ...` from the probe's file text, or the reason there is none.
static func priority_line(text: String, os_name: String) -> String:
	if os_name != "Windows":
		return "SIM_HOST_BOOT priority: not read (%s)" % os_name
	if text.strip_edges() == "":
		return "SIM_HOST_BOOT priority: the PowerShell probe wrote nothing (blocked or slow)"
	return "SIM_HOST_BOOT priority %s" % text.strip_edges()


## Starts the probe (Windows only) and prints its result [param after_sec] later, once the parent's bump has had time to land.
static func probe_priority(tree: SceneTree, after_sec: float = 4.0) -> void:
	var path := ProjectSettings.globalize_path("user://sim_priority_%d.txt" % OS.get_process_id())
	var command := priority_probe_command(OS.get_process_id(), path, OS.get_name())
	if command == "":
		print(priority_line("", OS.get_name()))  # check-logging: allow print (the SIM_HOST lines are the bench output perf_bench and soak read)
		return
	var _started := OS.create_process("powershell", ["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", command])
	tree.create_timer(after_sec).timeout.connect(func() -> void:
		var text := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
		print(priority_line(text, OS.get_name()))  # check-logging: allow print (the SIM_HOST lines are the bench output perf_bench and soak read)
		var _gone := DirAccess.remove_absolute(path))

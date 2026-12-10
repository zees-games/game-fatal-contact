extends RefCounted

## Which gs-sim release this process runs, for the profiler's `natives` line and the startup status line.
## Bootstrap leaves `addons/gs_sim/bin/.natives-<platform>` ("<tag> <platform>"), but a dot-file is never in an export's pack, so an
## exported client used to report "unknown". The chain: that file, the same file beside the executable, then `natives_id.json`
## (tools/stamp_natives.sh writes it before an export; `*.json` is in the preset's include_filter, so it ships), else "unknown".

const DIR := "res://addons/gs_sim/bin/"
const ID_FILE := "res://natives_id.json"


## The platform suffix bootstrap uses in the stamp's name: linux-x86_64, windows-x86_64, macos-arm64 and so on.
static func platform() -> String:
	var arch := Engine.get_architecture_name()
	match arch:
		"x86_64", "x86_32", "arm64", "arm32":
			pass
		_:
			arch = "x86_64"
	var os_name := OS.get_name().to_lower()
	if os_name == "macos":
		return "macos-%s" % arch
	return "%s-%s" % [("windows" if os_name == "windows" else "linux"), arch]


## The release tag ("v0.2.44"), or "unknown" when no stamp reached this build.
static func tag() -> String:
	var plat := platform()
	var paths: Array[String] = [DIR + ".natives-" + plat, OS.get_executable_path().get_base_dir().path_join(".natives-" + plat), DIR + ".natives"]
	for path: String in paths:
		if FileAccess.file_exists(path):
			var t := FileAccess.get_file_as_string(path).strip_edges().get_slice(" ", 0)
			if not t.is_empty():
				return t
	if FileAccess.file_exists(preload("fc_paths.gd").rebase(ID_FILE)):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(preload("fc_paths.gd").rebase(ID_FILE)))
		if parsed is Dictionary:
			var t := str((parsed as Dictionary).get(plat, ""))
			if not t.is_empty():
				return t
	return "unknown"

extends SceneTree

## Runs the motion course with Godot as the only program, for a sandbox with no shell (a Windows Nightly station).
## In a folder holding project.godot (launcher.project), this file and app.bin (build.sh):
##   godot --headless --path . --script res://launch.gd -- [--deadline s] [live.gd arguments]
## With --gallery [--clips a,b] it runs gallery.tscn (every animation on one posed figure) as one minimized client.
## Unpacks app.bin, starts the dedicated server and the minimized client, waits, kills what is left and writes out.zip
## (frames, concat lists, json, logs). encode.sh makes the clips from it. Exit 0 only when both ended cleanly.

const APP := "a"
const OUT := "out"
const LIVE := "res://tools/motion_course/live.tscn"
const GALLERY := "res://tools/motion_course/gallery.tscn"
## Seconds the other process gets to end by itself once one of the two has ended.
const GRACE := 30.0
const TAIL_LINES := 40

var _root := ""


func _initialize() -> void:
	_root = ProjectSettings.globalize_path("res://")
	quit(_main())


func _main() -> int:
	var deadline := 1500.0
	var forward: PackedStringArray = []
	var args := OS.get_cmdline_user_args()
	var gallery := false
	var i := 0
	while i < args.size():
		if args[i] == "--deadline" and i + 1 < args.size():
			deadline = float(args[i + 1])
			i += 2
			continue
		if args[i] == "--gallery":
			gallery = true
			i += 1
			continue
		forward.append(args[i])
		i += 1
	var app := _root.path_join(APP)
	var out := _root.path_join(OUT)
	var began := Time.get_ticks_msec()
	if not FileAccess.file_exists(app.path_join("project.godot")) and not _unpack(_root.path_join("app.bin"), app):
		return 1
	print("launch: unpacked in %.1f s" % ((Time.get_ticks_msec() - began) / 1000.0))
	DirAccess.make_dir_recursive_absolute(out)
	# user:// of both children stays inside the job folder, so no saved setting of this machine's player applies.
	var user := _root.path_join("u")
	DirAccess.make_dir_recursive_absolute(user)
	for variable: String in ["APPDATA", "LOCALAPPDATA", "XDG_DATA_HOME", "XDG_CONFIG_HOME"]:
		OS.set_environment(variable, user)
	OS.set_environment("MOTION_COMMIT", FileAccess.get_file_as_string(app.path_join("commit.txt")).strip_edges())
	if gallery:
		return _gallery(app, out, forward, deadline)
	var server := _start(app, out, "server", ["--headless"], forward)
	if server < 0:
		return 1
	var client := _start(app, out, "client", ["--audio-driver", "Dummy", "--resolution", "640x360", "--max-fps", "60"],
		forward + PackedStringArray(["--offscreen", "1"]))
	if client < 0:
		OS.kill(server)
		return 1
	var codes := _wait({"server": server, "client": client}, deadline)
	print("launch: exit %s after %.1f s" % [str(codes), (Time.get_ticks_msec() - began) / 1000.0])
	for role: String in ["server", "client"]:
		print("---- %s.log" % role)
		var lines := FileAccess.get_file_as_string(out.path_join(role + ".log")).split("\n", false)
		print("\n".join(lines.slice(maxi(lines.size() - TAIL_LINES, 0))))
	print("---- meta.json")
	print(FileAccess.get_file_as_string(out.path_join("meta.json")))
	var frames := _zip(out, _root.path_join("out.zip"))
	print("launch: out.zip holds %d frames" % frames)
	return 0 if codes.server == 0 and codes.client == 0 and frames > 0 else 1


func _gallery(app: String, out: String, forward: PackedStringArray, deadline: float) -> int:
	var log_file := out.path_join("gallery.log")
	var pid := OS.create_process(OS.get_executable_path(), PackedStringArray(["--audio-driver", "Dummy",
		"--resolution", "640x360", "--path", app, "--log-file", log_file, GALLERY, "--", "--out", out,
		"--offscreen", "1"]) + forward)
	if pid < 0:
		printerr("launch: could not start the gallery")
		return 1
	var codes := _wait({"gallery": pid}, deadline)
	var lines := FileAccess.get_file_as_string(log_file).split("\n", false)
	print("\n".join(lines.slice(maxi(lines.size() - TAIL_LINES * 3, 0))))
	var frames := _zip(out, _root.path_join("out.zip"))
	print("launch: exit %s, out.zip holds %d frames" % [str(codes), frames])
	return 0 if codes.gallery == 0 and frames > 0 else 1


func _start(app: String, out: String, role: String, engine: PackedStringArray, forward: PackedStringArray) -> int:
	var args := engine + PackedStringArray(["--path", app, "--log-file", out.path_join(role + ".log"), LIVE,
		"--", "--role", role, "--out", out]) + forward
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid < 0:
		printerr("launch: could not start the %s" % role)
	else:
		print("launch: %s pid %d" % [role, pid])
	return pid


## Exit codes by role; -1 for one that had to be killed.
func _wait(pids: Dictionary, deadline: float) -> Dictionary:
	var codes := {}
	var limit := Time.get_ticks_msec() + int(deadline * 1000.0)
	var first_end := 0
	while codes.size() < pids.size():
		OS.delay_msec(200)
		for role: String in pids:
			if not codes.has(role) and not OS.is_process_running(pids[role]):
				codes[role] = OS.get_process_exit_code(pids[role])
				if first_end == 0:
					first_end = Time.get_ticks_msec()
		var overdue := first_end > 0 and Time.get_ticks_msec() - first_end > int(GRACE * 1000.0)
		if codes.size() < pids.size() and (Time.get_ticks_msec() > limit or overdue):
			for role: String in pids:
				if not codes.has(role):
					printerr("launch: killing the %s (%s)" % [role, "the other ended" if overdue else "over --deadline"])
					OS.kill(pids[role])
					codes[role] = -1
	return codes


## pack.py's records, front to back.
func _unpack(pack: String, into: String) -> bool:
	var source := FileAccess.open(pack, FileAccess.READ)
	if source == null:
		printerr("launch: cannot open %s" % pack)
		return false
	var made := {}
	while source.get_position() < source.get_length():
		var entry := source.get_buffer(source.get_32()).get_string_from_utf8()
		var size := source.get_32()
		var packed := source.get_buffer(source.get_32())
		if entry.is_empty() or entry.contains("..") or entry.is_absolute_path():
			printerr("launch: bad entry '%s' in %s" % [entry, pack])
			return false
		var path := into.path_join(entry)
		if not made.has(path.get_base_dir()):
			made[path.get_base_dir()] = true
			DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			printerr("launch: cannot write %s (%d)" % [path, FileAccess.get_open_error()])
			return false
		if size > 0:
			file.store_buffer(packed.decompress(size, FileAccess.COMPRESSION_DEFLATE))
		file.close()
	return true


## Everything under [param dir] into [param zip]; returns the number of frames.
func _zip(dir: String, zip: String) -> int:
	var writer := ZIPPacker.new()
	writer.compression_level = ZIPPacker.COMPRESSION_NONE
	if writer.open(zip) != OK:
		printerr("launch: cannot write %s" % zip)
		return 0
	var frames := 0
	var folders: PackedStringArray = [""]
	while not folders.is_empty():
		var folder := folders[folders.size() - 1]
		folders.remove_at(folders.size() - 1)
		for sub: String in DirAccess.get_directories_at(dir.path_join(folder)):
			folders.append(folder.path_join(sub))
		for entry: String in DirAccess.get_files_at(dir.path_join(folder)):
			var path := folder.path_join(entry)
			writer.start_file(path)
			writer.write_file(FileAccess.get_file_as_bytes(dir.path_join(path)))
			writer.close_file()
			if entry.ends_with(".jpg"):
				frames += 1
	writer.close()
	return frames

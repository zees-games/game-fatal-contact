extends Node

## Memory ladder (not part of the game): RSS and engine static memory at boot, then after loading each layer a dedicated server preloads (or the res:// paths given after --). Flags after --: --list prints every cached resource, --trim calls malloc_trim through gdb to show how much RSS is freed-but-unreturned heap. Prints DEDBARE lines, then quits.

const STEPS := [
	"res://tools/ded_probe.gd",
	"res://game/fc_weapon_roles.gd",
	"res://game/fc_content.gd",
	"res://game/fc_config.gd",
	"res://game/fc_game.gd",
	"res://maps/fc_map.gd",
	"res://game/fc_module.gd",
	"res://game/fc_sim_server.gd",
	"res://game/fc_server.gd",
]


func _status_kb(key: String) -> int:
	var out: Array = []
	OS.execute("cat", ["/proc/%d/status" % OS.get_process_id()], out)
	for line in str(out[0]).split("\n"):
		if line.begins_with(key + ":"):
			return int(line.substr(key.length() + 1).strip_edges().split(" ")[0])
	return -1


func _say(tag: String) -> void:
	print("DEDBARE %s rss_kb=%d static_kb=%d" % [tag, _status_kb("VmRSS"), int(Performance.get_monitor(Performance.MEMORY_STATIC)) / 1024])


func _ready() -> void:
	_say("boot")
	var args: Array = Array(OS.get_cmdline_user_args())
	args = args.filter(func(a): return not str(a).begins_with("--"))
	var steps: Array = args if not args.is_empty() else STEPS
	for path: String in steps:
		if ResourceLoader.exists(path):
			var _s := load(path)
			_say(path.get_file())
			print("DEDBARE res=%d obj=%d" % [int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_COUNT))])
			if OS.get_cmdline_user_args().has("--trim"):
				var o: Array = []
				var rc := OS.execute("gdb", ["-p", str(OS.get_process_id()), "-batch", "-ex", "call (int)malloc_trim(0)"], o, true)
				print("DEDBARE gdb rc=%d %s" % [rc, str(o).substr(0, 300)])
				_say("after_trim")
			if OS.get_cmdline_user_args().has("--list"):
				_cached_census("res://")
	get_tree().quit(0)


func _walk(s: Script, depth: int, seen: Dictionary) -> void:
	if s == null or seen.has(s.resource_path) or depth > 6:
		return
	seen[s.resource_path] = true
	var consts := s.get_script_constant_map()
	var n := 0
	for k: String in consts:
		var v: Variant = consts[k]
		if v is Script:
			_walk(v, depth + 1, seen)
		elif v is Resource:
			print("DEDBARE   const %s%s.%s = %s %s" % ["  ".repeat(depth), s.resource_path.get_file(), k, (v as Resource).get_class(), (v as Resource).resource_path])


func _cached_census(root: String) -> void:
	var per: Dictionary = {}
	var stack: Array[String] = [root]
	while not stack.is_empty():
		var d: String = stack.pop_back()
		for sub in DirAccess.get_directories_at(d):
			if not sub.begins_with("."):
				stack.append(d.path_join(sub))
		for f in DirAccess.get_files_at(d):
			if f.get_extension() in ["gd", "tscn", "tres", "glb", "png", "ogg", "wav", "res", "gdshader"]:
				var p := d.path_join(f)
				if ResourceLoader.has_cached(p):
					var parts := p.trim_prefix("res://").split("/")
					var key := "/".join(parts.slice(0, 2 if parts[0] == "addons" else 1)) + " ." + f.get_extension()
					per[key] = int(per.get(key, 0)) + 1
					if OS.get_cmdline_user_args().has("--list"):
						print("DEDBARE   file %s" % p)
	var keys := per.keys()
	keys.sort()
	for k in keys:
		print("DEDBARE   cached %s = %d" % [k, per[k]])

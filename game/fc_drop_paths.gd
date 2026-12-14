## Path helpers for dropped maps (kept out of the client view): where a converted map sits under a dropped folder, and the
## process's arguments read as dropped paths.
extends RefCounted

## The name end of an original-textures pack (GSMapLocalMaps.ORIG_MARK, not reachable on older hosts).
const ORIG_MARK := "_orig"


## The first folder at or under [param dir], at most [param depth] folders down, holding a converted map (`<name>.json`
## beside `<name>.bin`; a negative depth is no limit), `convert` first then by name; empty when there is none. A `<map>_orig` pack in a pack's folder
## (`gs-map-convert regen --orig-textures` writes it there) is taken instead of that free one.
static func pack_dir_under(local_maps: Object, dir: String, depth: int) -> String:
	if str(local_maps.call(&"prefix_in", dir)) != "":
		for sub in DirAccess.get_directories_at(dir):
			if sub.to_lower().ends_with(ORIG_MARK) and str(local_maps.call(&"prefix_in", dir.path_join(sub))) != "":
				return dir.path_join(sub)
		return dir
	if depth == 0:
		return ""
	var subs := DirAccess.get_directories_at(dir)
	subs.sort()
	if subs.has("convert"):
		subs.remove_at(subs.find("convert"))
		subs.insert(0, "convert")
	for sub in subs:
		if sub.begins_with(".") or sub == "__MACOSX":
			continue
		var found := pack_dir_under(local_maps, dir.path_join(sub), depth - 1 if depth > 0 else depth)
		if found != "":
			return found
	return ""


## A `convert` folder dropped before this fix was copied as `user://maps/convert`; that copy of the same map would be found
## before the new `user://maps/<map>/convert` (scan order), so it goes.
static func forget_bare_convert(local_maps: Object, map_name: String) -> void:
	var old := "user://maps/convert"
	if str(local_maps.call(&"prefix_in", old)).get_file() == map_name:
		_remove_tree(old)


static func _remove_tree(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	d.include_hidden = true
	for sub in d.get_directories():
		_remove_tree(dir.path_join(sub))
	for file in d.get_files():
		var _gone := DirAccess.remove_absolute(dir.path_join(file))
	var _removed := DirAccess.remove_absolute(dir)


## The process's arguments, the engine's and the user's, minus the user options' values: `-- --out screenshots/x` is a tool's
## option, and its value being a folder that exists makes it no dropped map (a drop on the executable is an engine argument;
## `--map-path` stays the one user option that names a path).
static func cmdline_args() -> PackedStringArray:
	var all := OS.get_cmdline_args()
	var user := OS.get_cmdline_user_args()
	var i := 0
	while i < user.size():
		var arg := user[i]
		i += 1
		if arg.begins_with("--") and not arg.begins_with("--map-path"):
			if not arg.contains("=") and i < user.size() and not user[i].begins_with("-"):
				i += 1
			continue
		all.append(arg)
	return all

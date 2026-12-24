extends Node
## Added as a child by the FcAddonCheck autoload (fc_addon_check.tscn) only when addons are missing. Startup check for a checkout that has no addons.
## A plain git clone has no addons/ folder, because every addon is its own repository (listed in .gitignore and linked in by gs-bootstrap). Without
## them the game's scripts do not compile and the window stays empty, so this names what is missing and where to get it.

const RELEASES := "https://github.com/zees-games/game-fatal-contact/releases"
const BOOTSTRAP := "https://github.com/gamespice-platform/bootstrap"


func _ready() -> void:
	if not OS.has_feature("editor"):
		queue_free()
		return
	var missing: PackedStringArray = missing_addons()
	# One optional native addon (godot-sqlite in CI and the pack step) is not a checkout without addons:
	# act only when at least half of what .gitignore declares is gone.
	if missing.is_empty() or missing.size() * 2 < declared_addons():
		queue_free()
		return
	# The main scene is added after the autoloads; wait one frame to see whether it compiled.
	await get_tree().process_frame
	var scene: Node = get_tree().current_scene
	var script: Script = null
	if scene != null:
		script = scene.get_script() as Script
	var broken: bool = script == null or not script.can_instantiate()
	var text: String = message(missing)
	if not broken:
		queue_free()
		return
	push_error(text)
	if DisplayServer.get_name() == "headless":
		get_tree().quit(1)
		return
	_show(text)


## Every script file loaded so far. Godot 4.7 clears scripts one by one at exit, newest first, and stops early when
## clearing one frees the next (its last holder was the first one's preload): the statics and preload cycles of all
## older scripts then count as leaks, or not, by load order alone. Holding the scripts lets that walk finish; a leaked
## node or object is still reported. Godot 4.8 holds them itself.
static func cached_scripts(dir := "res://") -> Array[Resource]:
	var found: Array[Resource] = []
	for file: String in DirAccess.get_files_at(dir):
		if file.ends_with(".gd") and ResourceLoader.has_cached(dir + file):
			found.append(ResourceLoader.get_cached_ref(dir + file))
	for sub: String in DirAccess.get_directories_at(dir):
		if not sub.begins_with("."):
			found.append_array(cached_scripts(dir + sub + "/"))
	return found


## Every addon .gitignore declares that is not in addons/: the rule game.sh's check_addons uses,
## so a line right after "# bootstrap-optional" is skipped.
static func missing_addons() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var f: FileAccess = FileAccess.open("res://.gitignore", FileAccess.READ)  # pack-paths: host
	if f == null:
		return out
	var rule: RegEx = RegEx.create_from_string("^/addons/([^/]+)/?$")
	var optional: bool = false
	while not f.eof_reached():
		var line: String = f.get_line().strip_edges()
		if line.begins_with("# bootstrap-optional"):
			optional = true
			continue
		var m: RegExMatch = rule.search(line)
		if m != null and not optional and not DirAccess.dir_exists_absolute("res://addons/" + m.get_string(1)):
			out.append(m.get_string(1))
		optional = false
	return out


static func declared_addons() -> int:
	var f: FileAccess = FileAccess.open("res://.gitignore", FileAccess.READ)  # pack-paths: host
	if f == null:
		return 0
	var rule: RegEx = RegEx.create_from_string("^/addons/([^/]+)/?$")
	var n: int = 0
	while not f.eof_reached():
		if rule.search(f.get_line().strip_edges()) != null:
			n += 1
	return n


static func message(missing: PackedStringArray) -> String:
	return ("Fatal Contact cannot start: %d addon(s) are missing from addons/: %s.\n\n"
		+ "Download the bundled build, which has every addon in it: %s\n"
		+ "or, to develop, set up the project with gs-bootstrap: %s") % [
			missing.size(), ", ".join(missing), RELEASES, BOOTSTRAP]


func _show(text: String) -> void:
	var tree: SceneTree = get_tree()
	if tree.current_scene != null:
		tree.current_scene.queue_free()
	var panel: PanelContainer = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	var label: RichTextLabel = RichTextLabel.new()
	label.bbcode_enabled = false
	label.selection_enabled = true
	label.add_theme_font_size_override("normal_font_size", 22)
	label.text = text
	panel.add_child(label)
	var layer: CanvasLayer = CanvasLayer.new()
	layer.add_child(panel)
	add_child(layer)


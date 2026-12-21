extends Node

## The real keys in a real offline match: boots the client scene (a solo match with bots), presses F9 and then `;` as key
## events (the path a player's keyboard takes, not the API), and saves a frame after each to res://screenshots/.
## Prints one `KEYS` line per step with the state it found. Run on a GPU box (scene, so the client boots as in a real launch): tools/workbench_keys_shot.sh

const FRAMES_BOOT := 600
## A hosted match starts a second process first.
const BUILD_LIMIT_SEC := 180.0
const FRAMES_SETTLE := 45


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var client: Node = (load("res://game/fc.tscn") as PackedScene).instantiate()
	add_child(client)
	var deadline := Time.get_ticks_msec() + int(BUILD_LIMIT_SEC * 1000.0)
	while client.get("game") == null and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	for _i in range(FRAMES_BOOT):
		await get_tree().process_frame
	var wb := _find_workbench(get_tree().root)
	var remote: Variant = client.get("_workbench_remote")
	print("KEYS workbench found: ", wb != null, ", hosted: ", client.get("_sim_host") != null,
		", owner: ", remote != null and bool((remote as Object).get("owner")))
	_shot("fc_keys_0_match")
	_press(KEY_F9)
	for _i in range(FRAMES_SETTLE):
		await get_tree().process_frame
	var editing := _any_mode_active(get_tree().root)
	print("KEYS after F9: map editor active: ", editing)
	_shot("fc_keys_1_f9")
	_press(KEY_F9)
	for _i in range(FRAMES_SETTLE):
		await get_tree().process_frame
	_press(KEY_SEMICOLON)
	for _i in range(FRAMES_SETTLE):
		await get_tree().process_frame
	print("KEYS after ; : workbench open: ", wb != null and wb.is_open())
	_shot("fc_keys_2_workbench")
	get_tree().quit(0 if editing and wb != null and wb.is_open() else 1)


func _press(code: Key) -> void:
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.pressed = down
		Input.parse_input_event(ev)


func _find_workbench(node: Node) -> GSGameWorkbench:
	if node is GSGameWorkbench:
		return node
	for child in node.get_children():
		var found := _find_workbench(child)
		if found != null:
			return found
	return null


func _any_mode_active(node: Node) -> bool:
	if node is GSGameMapEditMode and (node as GSGameMapEditMode).is_active():
		return true
	for child in node.get_children():
		if _any_mode_active(child):
			return true
	return false


func _shot(name: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://screenshots"))
	var img := get_viewport().get_texture().get_image()
	var path := "res://screenshots/%s.png" % name
	print("KEYS saved ", path, " ", img.save_png(ProjectSettings.globalize_path(path)))

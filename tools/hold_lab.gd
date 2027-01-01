extends "anim_review.gd"

## Every weapon held by any avatar in the match's own client: its map light, camera, figure, IK and view model.
## `tools/hold_lab.sh` opens the tuning window; `tools/hold_lab.sh --sheets` writes contact sheets. See docs/anim-review.md.

const Figure := preload("../game/fc_player_figure.gd")
const Bodies := preload("../game/fc_team_bodies.gd")
const Avatars := preload("../game/fc_avatars.gd")
const Data := preload("../game/fc_hold_tuning_data.gd")
const DATA_PATH := "res://game/fc_hold_tuning_data.gd"
const CLIPS: PackedStringArray = ["idle", "walk", "run", "crouch", "aim", "fire", "reload", "draw", "throw"]
## Match bodies first (head about 1.5 m on 1.8 m), then stock people of different builds (about 1.0 m).
const AVATARS := "swat,military,trooper,scout,kenney_a"
const TEAM_BODIES: PackedStringArray = ["swat", "military"]
const KEYS := {"walk": [&"gs_fps_forward", &"gs_fps_walk"], "run": [&"gs_fps_forward", &"gs_fps_sprint"], "crouch": [&"gs_fps_crouch"]}
const HELD_ACTIONS: PackedStringArray = ["gs_fps_forward", "gs_fps_walk", "gs_fps_sprint", "gs_fps_crouch", "arena_aim", "arena_fire", "arena_reload"]
const STYLE_FIELDS: PackedStringArray = ["ready_grip", "ready_turn", "aim_grip", "aim_turn", "sprint_grip", "sprint_turn", "reload_grip", "reload_turn", "swap_grip", "swap_turn", "support"]
const ART_FIELDS: PackedStringArray = ["view_offset", "view_rotation", "aim_offset", "aim_rotation", "world_offset", "world_rotation", "support_grip", "world_support_grip"]
const PAGE_ROWS := 8
const CELL_HEIGHT := 270

var _side: SubViewport = null
var _side_cam: Camera3D = null
var _labels: Array[Label] = []
var _home := Vector3.ZERO
var _own_avatar: GSAvatar = null
var _styles_edit: Dictionary = {}
var _art_edit: Dictionary = {}
var _pick: Dictionary = {}
var _replay := true
var _spins: Array[SpinBox] = []
var _fields: OptionButton = null
var _status: Label = null


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	out_dir = _arg(args, "--out", "screenshots/hold_lab")
	await _wait(16.0)
	var gate: Variant = client.get("gate")
	for i in 240:
		if gate == null or (gate as Object).call(&"is_open"):
			break
		await _wait(0.5)
	var map := _arg(args, "--map", "")
	if map != "":
		var changed: GSResult = await client.call(&"change_from_menu", StringName("map:" + map))
		if not changed.ok:
			printerr("HOLDLAB no map %s: %s" % [map, changed.error])
			quit(1)
			return
		await _wait(4.0)
	_build_lab()
	await _wait(1.0)
	var ids := ClipRules.weapon_ids()
	var only := _arg(args, "--only", "")
	if only != "":
		ids.assign(only.split(","))
	if args.has("--sheets"):
		await _sheets(ids, _arg(args, "--avatars", AVATARS).split(","), _arg(args, "--clips", "idle,aim").split(","),
			_arg(args, "--views", "front,side").split(","))
	else:
		_window(ids, _arg(args, "--avatars", AVATARS).split(","))
		await _play()


## The match as it is (its level, light and HUD scope), plus the outside cameras. Unlike the reviews, nothing is hidden or added.
func _build_lab() -> void:
	var me = client.get("player")
	me.health.invulnerable = true
	if me.arsenal.carry != null:
		me.arsenal.carry.enabled = false
	_home = me.controller.state.position
	_own_avatar = me.avatar
	_styles_edit = Data.STYLES.duplicate(true)
	_art_edit = Data.ART.duplicate(true)
	_views = GSGameVisualQaViews.new()
	_views.cull_mask = 0xFFFFF & ~VIEW_LAYER & ~ARMS_LAYER
	_views.fov = 40.0
	_views.opponent_offset = Vector3(-1.3, 1.3, -2.4)
	_views.opponent_look_height = 0.95
	_views.behind_offset = Vector3(1.3, 1.6, 2.3)
	_views.behind_look_height = 0.95
	_views.setup(root, root.world_3d)
	_side = SubViewport.new()
	_side.size = _views.size
	_side.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_side.world_3d = root.world_3d
	root.add_child(_side)
	_side_cam = Camera3D.new()
	_side_cam.fov = _views.fov
	_side_cam.cull_mask = _views.cull_mask
	_side.add_child(_side_cam)
	for view: SubViewport in [_views.opponent_view, _side, _views.behind_view]:
		var label := Label.new()
		label.add_theme_font_size_override(&"font_size", 28)
		label.add_theme_constant_override(&"outline_size", 8)
		label.add_theme_color_override(&"font_outline_color", Color.BLACK)
		view.add_child(label)
		_labels.append(label)
	# Figures no camera in this list sees are stepped as far away: no carry, no aim (gs-player-char).
	var watchers: Variant = (GSHumanoidFrames as Script).get(&"watchers")
	if watchers is Array:
		for cam: Camera3D in [_views.opponent_camera, _views.behind_camera, _side_cam]:
			(watchers as Array).append(cam)
	RenderingServer.frame_pre_draw.connect(_stage_between)
	var presentation = client.get("presentation")
	if presentation != null and presentation.settings != null:
		var _off: Variant = presentation.settings.set_value(GSOwnBodySetting.KEY, false)
	_hide_ui()


func _stage_views() -> void:
	super._stage_views()
	var me = client.get("player")
	var feet: Vector3 = me.controller.state.position
	var turn := Basis(Vector3.UP, deg_to_rad(float(me.controller.state.yaw)))
	_side_cam.global_position = feet + turn * Vector3(2.7, 1.2, -0.2)
	_side_cam.look_at(feet + turn * Vector3(0.0, 0.95, -0.2))


## "swat"/"military" are the team bodies a match forces; any other name is a stock body (fc_avatars.gd).
func _wear_avatar(key: String) -> void:
	var me = client.get("player")
	var team := key in TEAM_BODIES
	client.get("game").config.set(&"team_bodies", "fc_" + key if team else "")
	if team:
		me.avatar = _own_avatar
	else:
		var avatar := GSAvatar.make(Avatars.SCHEMA_ID)
		avatar.set_part(Avatars.SLOT_BODY, StringName("fc_body_" + key.trim_prefix("fc_body_")))
		me.avatar = avatar
	await _wait(1.0)
	me.rebuild_body()
	await _wait(0.5)
	var figure: Node3D = me.figure
	var head := _head_height(figure)
	var high: bool = figure != null and is_same(figure.carry.get(&"class_styles"), Figure._carry_styles_high())
	print("HOLDLAB avatar %s: team bodies %s, head %.2f m, %s hold set" % [key, str(Bodies._bodies) if team else "off",
		head, "tall-body" if high else "stock"])


## The head bone's rest height over the figure's feet, as the figure measures it to choose a hold set; -1 without one.
func _head_height(figure: Node3D) -> float:
	var sk: Skeleton3D = figure.skeleton() if figure != null else null
	var head := sk.find_bone("Head") if sk != null else -1
	if head < 0:
		return -1.0
	var at := sk.get_bone_global_rest(head).origin
	var up: Node = sk
	while up != figure and up is Node3D:
		at = (up as Node3D).transform * at
		up = up.get_parent()
	return at.y


func _release() -> void:
	for action in HELD_ACTIONS:
		Input.action_release(StringName(action))


## Brings the player into [param clip] and leaves it there. Returns why the weapon has no such clip, or "".
func _hold(id: StringName, def: GSWeaponDef, clip: String) -> String:
	var me = client.get("player")
	_release()
	me.controller.state.position = _home
	await _ensure_in_hand(me, id, def)
	match clip:
		"walk", "run", "crouch":
			for action: StringName in KEYS[clip]:
				Input.action_press(action)
			await _wait(0.8)
		"aim":
			Input.action_press(&"arena_aim")
			await _wait(0.8)
		"fire":
			Input.action_press(&"arena_fire")
			await _wait(0.12)
		"reload":
			if not def.uses_magazine():
				return "no magazine"
			me.arsenal.current().magazine = 0
			Input.action_press(&"arena_reload")
			await _wait(0.8)
		"draw":
			for key: StringName in me.arsenal.catalogue.ids():
				if me.arsenal.catalogue.get_def(key).slot != def.slot and me.arsenal.give(key).ok:
					me.arsenal.equip(me.arsenal.catalogue.get_def(key).slot)
					break
			await _wait(0.8)
			_switch_to(me, def.slot)
			await _wait(0.2)
		"throw":
			if def.uses_magazine():
				return "not thrown"
			Input.action_press(&"arena_aim" if id == &"knife" else &"arena_fire")
			await _wait(0.6)
		_:
			await _wait(0.4)
	return ""


func _give(id: StringName) -> GSWeaponDef:
	var me = client.get("player")
	var given: GSResult = me.arsenal.give(id)
	if not given.ok:
		printerr("HOLDLAB %s: %s" % [id, given.error.message])
		return null
	return (given.value as GSWeaponSlot).def


func _caption(text: String) -> void:
	for label in _labels:
		label.text = text


# contact sheets

## One page per clip and PAGE_ROWS weapons: a row per weapon, a column per avatar, each cell the asked views side by side.
func _sheets(ids: Array[String], avatars: PackedStringArray, clips: PackedStringArray, views: PackedStringArray) -> void:
	var dir := out_dir + "/sheets"
	DirAccess.make_dir_recursive_absolute(dir)
	var saved := 0
	for first in range(0, ids.size(), PAGE_ROWS):
		var page_ids := ids.slice(first, first + PAGE_ROWS)
		var pages: Dictionary = {}
		for a in avatars.size():
			await _wear_avatar(avatars[a])
			for row in page_ids.size():
				var id := StringName(page_ids[row])
				var def := _give(id)
				if def == null:
					continue
				for clip in clips:
					var why: String = await _hold(id, def, clip)
					if why != "":
						continue
					_caption("%s\n%s %s" % [id, avatars[a], clip])
					var cell := await _cell(views)
					if not pages.has(clip):
						var page := Image.create_empty(cell.get_width() * avatars.size(), CELL_HEIGHT * page_ids.size(), false, Image.FORMAT_RGB8)
						pages[clip] = page
					(pages[clip] as Image).blit_rect(cell, Rect2i(Vector2i.ZERO, cell.get_size()), Vector2i(a * cell.get_width(), row * CELL_HEIGHT))
					_release()
		for clip: String in pages:
			var path := "%s/%s_%02d_sheet.png" % [dir, clip, first / PAGE_ROWS]
			var err := (pages[clip] as Image).save_png(path)
			saved += 1 if err == OK else 0
			print("HOLDLAB sheet %s (%s) %s" % [path, ",".join(page_ids), error_string(err)])
	print("HOLDLAB: %d sheets" % saved)
	quit(0 if saved > 0 else 1)


func _cell(views: PackedStringArray) -> Image:
	for i in 2:
		await process_frame
		await RenderingServer.frame_post_draw
	var sources := {"fp": root, "front": _views.opponent_view, "side": _side, "behind": _views.behind_view}
	var parts: Array[Image] = []
	var width := 0
	for view in views:
		var image := (sources[view] as Viewport).get_texture().get_image()
		image.convert(Image.FORMAT_RGB8)
		image.resize(image.get_width() * CELL_HEIGHT / image.get_height(), CELL_HEIGHT, Image.INTERPOLATE_BILINEAR)
		parts.append(image)
		width += image.get_width()
	var cell := Image.create_empty(width, CELL_HEIGHT, false, Image.FORMAT_RGB8)
	var x := 0
	for image in parts:
		cell.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i(x, 0))
		x += image.get_width()
	return cell


# the tuning window

func _window(ids: Array[String], avatars: PackedStringArray) -> void:
	root.gui_embed_subwindows = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	client.set("mouse_capture_override", false)
	var window := Window.new()
	window.title = "Hold lab (the main window is first person)"
	window.size = Vector2i(1100, 700)
	window.position = Vector2i(40, 60)
	window.close_requested.connect(quit)
	root.add_child(window)
	var page := VBoxContainer.new()
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	window.add_child(page)
	var bar := HBoxContainer.new()
	page.add_child(bar)
	_picker(bar, "weapon", PackedStringArray(ids))
	_picker(bar, "avatar", avatars)
	_picker(bar, "clip", CLIPS)
	var edit := HBoxContainer.new()
	page.add_child(edit)
	_fields = OptionButton.new()
	for field in STYLE_FIELDS:
		_fields.add_item("carry class: " + field)
	for field in ART_FIELDS:
		_fields.add_item("this weapon: " + field)
	_fields.item_selected.connect(func(_i: int) -> void: _show_value())
	edit.add_child(_fields)
	for axis in 3:
		var spin := SpinBox.new()
		spin.min_value = -360.0
		spin.max_value = 360.0
		spin.step = 0.005
		spin.prefix = "xyz"[axis]
		spin.value_changed.connect(func(_v: float) -> void: _edit_value())
		edit.add_child(spin)
		_spins.append(spin)
	var save := Button.new()
	save.text = "Save to " + DATA_PATH.get_file()
	save.pressed.connect(_save_data)
	edit.add_child(save)
	_status = Label.new()
	page.add_child(_status)
	var shots := HBoxContainer.new()
	shots.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(shots)
	for view: SubViewport in [_views.opponent_view, _side, _views.behind_view]:
		var rect := TextureRect.new()
		rect.texture = view.get_texture()
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		shots.add_child(rect)


func _picker(bar: HBoxContainer, key: String, values: PackedStringArray) -> void:
	var button := OptionButton.new()
	for value in values:
		button.add_item(value)
	_pick[key] = button
	button.item_selected.connect(func(_i: int) -> void: _replay = true)
	bar.add_child(button)


func _picked(key: String) -> String:
	var button: OptionButton = _pick[key]
	return button.get_item_text(button.selected)


## Holds the picked clip and plays it again every few seconds (a reload, a draw or a shot is over by then).
func _play() -> void:
	var worn := ""
	while true:
		_replay = false
		if _picked("avatar") != worn:
			worn = _picked("avatar")
			await _wear_avatar(worn)
		var id := StringName(_picked("weapon"))
		var def := _give(id)
		var why: String = await _hold(id, def, _picked("clip")) if def != null else "cannot give"
		_status.text = why
		_show_value()
		for i in 30:
			if _replay:
				break
			await _wait(0.1)


## The carry style the figure holds now and the data key it saves under, or the weapon's art.
func _target() -> Array:
	var field := _fields.get_item_text(_fields.selected).get_slice(": ", 1)
	if _fields.selected >= STYLE_FIELDS.size():
		var id := _picked("weapon")
		return [AwWeaponArtTable.get_art(StringName(id)), id, field, _art_edit]
	var me = client.get("player")
	var style: Resource = me.figure.carry.style if me.figure != null else null
	var normal: Dictionary = Figure._carry_styles()
	for kind: StringName in normal:
		if normal[kind] == style:
			return [style, str(kind), field, _styles_edit]
	var high: Dictionary = Figure._carry_styles_high()
	for kind: StringName in high:
		if high[kind] == style:
			return [style, "high:" + str(kind), field, _styles_edit]
	return [null, "", field, _styles_edit]


func _show_value() -> void:
	var target := _target()
	var value := Vector3.INF
	if target[0] != null:
		value = (target[0] as Resource).get(StringName(target[2]))
	for axis in 3:
		_spins[axis].editable = value.is_finite()
		_spins[axis].set_value_no_signal(value[axis] if value.is_finite() else 0.0)
	_status.text = "editing %s %s%s" % [target[1], target[2], "" if value.is_finite() else " (unset for this one)"]


func _edit_value() -> void:
	var target := _target()
	if target[0] == null:
		return
	var value := Vector3(_spins[0].value, _spins[1].value, _spins[2].value)
	(target[0] as Resource).set(StringName(target[2]), value)
	var rows: Dictionary = target[3]
	if not rows.has(target[1]):
		rows[target[1]] = {}
	rows[target[1]][target[2]] = [snappedf(value.x, 0.001), snappedf(value.y, 0.001), snappedf(value.z, 0.001)]
	var me = client.get("player")
	if _fields.selected >= STYLE_FIELDS.size():
		# The hand and the view model read the art when they equip.
		me.held.clear()
		var view := _view_model(me)
		if view != null:
			var _shown: Variant = view.equip(target[0] as AwWeaponVisual)
	elif me.figure != null:
		me.figure.carry.call(&"_set_style", me.figure.carry.style)


func _save_data() -> void:
	var text := FileAccess.get_file_as_string(DATA_PATH)
	var head := text.substr(0, text.find("const STYLES"))
	var file := FileAccess.open(DATA_PATH, FileAccess.WRITE)
	if head == "" or file == null:
		_status.text = "not saved: cannot write " + DATA_PATH
		return
	file.store_string("%sconst STYLES: Dictionary = %s\nconst ART: Dictionary = %s\n" % [head, JSON.stringify(_styles_edit, "\t"), JSON.stringify(_art_edit, "\t")])
	file.close()
	_status.text = "saved; restart the match to load it"

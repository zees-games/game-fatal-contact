extends Control
## The control point row under the score strip: one holographic emblem per point in line order, lit in
## its owner's side colour, an arc of the capturing side's colour for its progress, greyed
## and hatched where neither side may start. Draws handed rows (`present`), reads no game state.

const FcHudGlance := preload("fc_hud_glance.gd")
const Look := preload("fc_hud_look.gd")
const EMBLEM := preload("fc_cp_hud.gdshader")

const RADIUS := 17.0
## The emblem's quad past the disc, for its ring and halo.
const GLOW := 8.0
const NEUTRAL := Color(0.62, 0.86, 0.95)
const SPACING := 50.0
const RED := 1
const BLUE := 2

## One row per point: `label` String, `owner` and `capturing` team ids, `progress` 0..1,
## `locked` bool (neither side may start it now).
var rows: Array[Dictionary] = []
## Per point, its emblem; each carries its label as its only child.
var _emblems: Array[ColorRect] = []


func present(p_rows: Array[Dictionary]) -> void:
	if p_rows == rows:
		return
	rows = p_rows
	visible = not rows.is_empty()
	_show_rows()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED or what == NOTIFICATION_THEME_CHANGED:
		_show_rows()


## The discs at full size, centred on the top of the box.
func footprint() -> Rect2:
	if rows.is_empty():
		return Rect2()
	var w := float(rows.size() - 1) * SPACING + (RADIUS + 4.0) * 2.0
	return Rect2(size.x * 0.5 - w * 0.5, 0.0, w, (RADIUS + 4.0) * 2.0)


static func _side(team: int) -> Color:
	return FcHudGlance.RED if team == RED else FcHudGlance.BLUE


# hot-script: a row changed (a capture moving, a point changing hands).
func _show_rows() -> void:
	while _emblems.size() < rows.size():
		_emblems.append(_new_emblem())
	for i in _emblems.size():
		var emblem := _emblems[i]
		emblem.visible = i < rows.size()
		if not emblem.visible:
			continue
		var row: Dictionary = rows[i]  # perf-lint: allow untyped_array a control point row from the objective's own list
		var at := Vector2(size.x * 0.5 + (float(i) - float(rows.size() - 1) * 0.5) * SPACING, RADIUS + 4.0)
		emblem.position = at - emblem.size * 0.5
		var owner := int(row.get("owner", 0))
		var by := int(row.get("capturing", 0))
		var tint := _side(owner) if owner > 0 else NEUTRAL
		var look := emblem.material as ShaderMaterial
		look.set_shader_parameter(&"tint", tint)
		look.set_shader_parameter(&"capture_tint", _side(by).lightened(0.25) if by > 0 else tint)
		look.set_shader_parameter(&"progress", clampf(float(row.get("progress", 0.0)), 0.0, 1.0) if by > 0 else 0.0)
		look.set_shader_parameter(&"locked", 1.0 if bool(row.get("locked", false)) else 0.0)
		var label := emblem.get_child(0) as Label
		label.text = String(row.get("label", ""))
		label.add_theme_color_override(&"font_color", tint.lightened(0.7))


# hot-script: as many times as the map has points.
func _new_emblem() -> ColorRect:
	var emblem := ColorRect.new()
	emblem.size = Vector2.ONE * (RADIUS + GLOW) * 2.0
	emblem.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var look := ShaderMaterial.new()
	look.shader = EMBLEM
	emblem.material = look
	var label := Label.new()
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_override(&"font", Look.feedback_font(true))
	label.add_theme_font_size_override(&"font_size", 18)
	label.add_theme_color_override(&"font_outline_color", Color(0.0, 0.03, 0.08, 0.9))
	label.add_theme_constant_override(&"outline_size", 5)
	emblem.add_child(label)
	add_child(emblem)
	return emblem

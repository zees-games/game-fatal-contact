extends HBoxContainer
## One "+points  Victim" line by the crosshair, in the HUD theme's look. A dark theme draws a readout: a slim plate that
## wipes in, an accent edge and tracked type, the name typing on. The bright theme ("Arcade") keeps bold outlined gold.
## The words are child Labels; the plate is drawn behind them.

const FcHudGlance := preload("fc_hud_glance.gd")
const Look := preload("fc_hud_look.gd")

## Seconds the plate takes to wipe in.
const IN_SEC := 0.16
const HEIGHT := 28.0
const PAD := 12.0
const CUT := 8.0

var _points: Label = null
var _name: Label = null
var _reveal := 0.0
var _bright := false


func setup(points: String, victim: String) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override(&"separation", 22)
	_points = _label(points)
	if victim != "":
		_name = _label(victim)
		_name.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(label)
	return label


## Takes the theme's colours; call once in the tree, where the HUD's theme reaches it.
func _ready() -> void:
	_bright = FcHudGlance.Ink.bright(self) >= 0.5
	var accent := Look.tech_accent(self)
	_dress(_points, FcHudGlance.Ink.c(self, &"highlight") if _bright else accent, 20, 1)
	if _name != null:
		_dress(_name, FcHudGlance.Ink.c(self, &"text"), 17, 1)
	step(0.0)


func _dress(label: Label, colour: Color, font_size: int, tracking: int) -> void:
	label.add_theme_font_override(&"font", Look.feedback_font(true) if _bright else Look.tech_font(tracking))
	label.add_theme_font_size_override(&"font_size", 22 if _bright else font_size)
	label.add_theme_color_override(&"font_color", colour)
	label.add_theme_color_override(&"font_outline_color", FcHudGlance.Ink.c(self, &"ink"))
	label.add_theme_constant_override(&"outline_size", 7 if _bright else 3)


## [param age] seconds since the line appeared.
func step(age: float) -> void:
	var reveal := 1.0 if _bright else clampf(age / IN_SEC, 0.0, 1.0)
	if _name != null:
		_name.visible_ratio = 1.0 if _bright else clampf((age - IN_SEC * 0.5) / IN_SEC, 0.0, 1.0)
	if not is_equal_approx(reveal, _reveal):
		_reveal = reveal
		queue_redraw()


func _draw() -> void:
	if _bright or _points == null or _reveal <= 0.0:
		return
	var accent := Look.tech_accent(self)
	var plate := FcHudGlance.Ink.c(self, &"plate")
	var last: Label = _name if _name != null else _points
	var full := last.position.x + last.size.x + PAD * 2.0
	var width := full * (1.0 - pow(1.0 - _reveal, 3.0))
	var left := -PAD
	var top := (size.y - HEIGHT) * 0.5
	var right := left + width
	var bottom := top + HEIGHT
	var cut := minf(CUT, width)
	var shape := PackedVector2Array([ # perf-lint: allow alloc redrawn only during the wipe-in
		Vector2(left, top), Vector2(right, top), Vector2(right, bottom - cut),
		Vector2(right - cut, bottom), Vector2(left, bottom),
	])
	var solid := Color(plate, plate.a * 0.85)
	var thin := Color(plate, plate.a * 0.35)
	if width > cut:
		draw_polygon(shape, PackedColorArray([solid, thin, thin, thin, solid])) # perf-lint: allow alloc redrawn only during the wipe-in
	# The accent edge, a hairline under the plate fading out, and the cut corner.
	draw_rect(Rect2(left, top, 2.0, HEIGHT), accent)
	draw_polyline_colors(
		PackedVector2Array([Vector2(left, bottom), Vector2(right - cut, bottom)]), # perf-lint: allow alloc redrawn only during the wipe-in
		PackedColorArray([Color(accent, 0.6), Color(accent, 0.05)]), 1.0 # perf-lint: allow alloc redrawn only during the wipe-in
	)
	draw_line(Vector2(right - cut, bottom), Vector2(right, bottom - cut), Color(accent, 0.7), 1.0, true)
	if _name != null and _reveal >= 1.0:
		var x := _name.position.x - 11.0
		draw_line(Vector2(x - 3.0, bottom - 8.0), Vector2(x + 3.0, top + 8.0), Color(accent, 0.45), 1.0, true)
	if _reveal < 1.0:
		draw_rect(Rect2(right - 2.0, top, 2.0, HEIGHT - cut), Color(accent.lightened(0.5), 0.9))

extends GSSimFcKillTag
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

extends GSSimFcMedalRow
## The medals of the followed player's last kills: icon, name, scale in, hold, fade. Its own file because the HUD's functions named it, and an outer script naming its inner class from a function body made the parser depend on itself:
## a cycle GDScript never frees (CI perf-smoke mem_mb). The HUD reaches it as `MedalRow`.

const FcAwards := preload("fc_awards.gd")
const FcHudGlance := preload("fc_hud_glance.gd")
const Look := preload("fc_hud_look.gd")

const IN_SEC := 0.22
const HOLD_SEC := 2.4
const OUT_SEC := 0.5
const STAGGER_SEC := 0.14
const SPACING := 134.0
const RADIUS := 30.0
const MAX_SHOWN := 6
var shown: Array[Dictionary] = []

func add(medal: int, label: String, delay: float = 0.0) -> void:
	var look := Look.medal_look(medal)
	shown.append({
		"medal": medal, "label": label, "icon": Look.medal_icon(String(look[0])),
		"colour": look[1], "age": -delay, "x": NAN,
	})
	while shown.size() > MAX_SHOWN:
		shown.remove_at(0)

## Every medal still on screen, in order: what a check reads.
func labels() -> PackedStringArray:
	var out := PackedStringArray()
	for m in shown:
		out.append(String(m["label"]))
	return out

## The row's centre height; negative is the usual 27 % of the frame. The HUD lowers it under a scope's lens.
var centre_y := -1.0

func _centre() -> Vector2:
	return Vector2(size.x * 0.5, centre_y if centre_y >= 0.0 else size.y * 0.27)

## A medal's name as drawn: "Headshot!" on the bright theme, tracked capitals on the rest.
func _title(label: String, bright: bool) -> String:
	return "%s!" % label if bright else label.to_upper() # perf-lint: allow string_build only while a medal shows

## Every medal on screen at full size, its badge and its name under it.
func footprint() -> Rect2:
	var centre := _centre()
	var bright := FcHudGlance.Ink.bright(self) >= 0.5
	var font := Look.feedback_font(true) if bright else Look.tech_font(2)
	var out := Rect2()
	for m in shown:
		if float(m["age"]) < 0.0 or is_nan(float(m["x"])):
			continue
		var w := maxf((RADIUS + 4.0) * 2.0,
			font.get_string_size(_title(String(m["label"]), bright), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 20 if bright else 13).x + 6.0)
		var one := Rect2(centre.x + float(m["x"]) - w * 0.5, centre.y - RADIUS - 4.0, w, RADIUS * 2.0 + 38.0)
		out = one if not out.has_area() else out.merge(one)
	return out

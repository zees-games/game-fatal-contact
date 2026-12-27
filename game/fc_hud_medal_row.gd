extends Control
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

func advance(delta: float) -> void:
	if shown.is_empty():
		return
	var life := IN_SEC + HOLD_SEC + OUT_SEC
	for i in range(shown.size() - 1, -1, -1):
		shown[i]["age"] = float(shown[i]["age"]) + delta
		if float(shown[i]["age"]) >= life:
			shown.remove_at(i)
	# Slots for the ones that have appeared; each slides to its own.
	var visible_now: Array[Dictionary] = []
	for m in shown:
		if float(m["age"]) >= 0.0:
			visible_now.append(m)
	for i in range(visible_now.size()):
		var target := (float(i) - float(visible_now.size() - 1) * 0.5) * SPACING
		var m := visible_now[i]
		m["x"] = target if is_nan(float(m["x"])) else lerpf(float(m["x"]), target, minf(1.0, delta * 12.0))
	queue_redraw()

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

func _draw() -> void:
	var centre := _centre()
	var bright := FcHudGlance.Ink.bright(self) >= 0.5
	for i in range(shown.size()):
		var m := shown[i]
		var age := float(m["age"])
		if age < 0.0 or is_nan(float(m["x"])):
			continue
		var fade := clampf((IN_SEC + HOLD_SEC + OUT_SEC - age) / OUT_SEC, 0.0, 1.0)
		var at := centre + Vector2(float(m["x"]), 0.0)
		if bright:
			_draw_badge(i, at, age, fade)
		else:
			_draw_hex(i, at, age, fade)

## The tally on a multi-kill's badge, or "".
static func _tally(medal: int) -> String:
	return (
		"2" if medal == FcAwards.Medal.DOUBLE_KILL
		else "3" if medal == FcAwards.Medal.TRIPLE_KILL
		else "4+" if medal == FcAwards.Medal.MULTI_KILL else ""
	)

## The bright theme ("Arcade"): the first HUD's white-ringed coloured badge, popping past full size.
func _draw_badge(i: int, at: Vector2, age: float, fade: float) -> void:
	var m := shown[i]
	var grow := 1.0
	if age < IN_SEC:
		var t := age / IN_SEC
		grow = lerpf(0.2, 1.3, t / 0.6) if t < 0.6 else lerpf(1.3, 1.0, (t - 0.6) / 0.4)
	var r := RADIUS * grow
	var colour: Color = m["colour"]
	draw_circle(at + Vector2(0.0, 3.0), r + 4.0, Color(0.0, 0.0, 0.0, 0.35 * fade))
	draw_circle(at, r + 3.5, Color(1.0, 1.0, 1.0, 0.92 * fade))
	draw_circle(at, r, Color(colour.darkened(0.25), fade))
	draw_circle(at - Vector2(0.0, r * 0.12), r * 0.86, Color(colour, fade))
	var icon: Texture2D = m["icon"]
	if icon != null:
		var side := r * 1.4
		draw_texture_rect(icon, Rect2(at - Vector2(side, side) * 0.5, Vector2(side, side)), false, Color(1.0, 1.0, 1.0, fade))
	var tally := _tally(int(m["medal"]))
	if tally != "":
		var badge := at + Vector2(r * 0.72, r * 0.62)
		draw_circle(badge, 12.0 * grow, Color(1.0, 1.0, 1.0, fade))
		draw_circle(badge, 10.0 * grow, Color(colour.darkened(0.35), fade))
		draw_string(
			Look.feedback_font(), badge + Vector2(-20.0, 5.0 * grow), tally, HORIZONTAL_ALIGNMENT_CENTER,
			40.0, int(14.0 * grow), Color(1.0, 1.0, 1.0, fade)
		)
	Look.draw_outlined(
		self, Look.feedback_font(true), at + Vector2(-90.0, r + 26.0), _title(String(m["label"]), true),
		int(20.0 * minf(grow, 1.15)), Color(1.0, 1.0, 1.0, fade), 6, HORIZONTAL_ALIGNMENT_CENTER, 180.0
	)

## A pointed-top hexagon's corners, closed.
static func _hexagon(at: Vector2, r: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(7):
		out.append(at + Vector2.from_angle(TAU * float(i % 6) / 6.0 - PI * 0.5) * r)
	return out

## Every other theme: a thin hex frame in the theme's accent, tinted by the medal, settling in as a ring leaves it.
func _draw_hex(i: int, at: Vector2, age: float, fade: float) -> void:
	var m := shown[i]
	var t := clampf(age / IN_SEC, 0.0, 1.0)
	var eased := 1.0 - pow(1.0 - t, 3.0)
	var alpha := fade * eased
	var r := RADIUS * lerpf(1.35, 1.0, eased)
	var accent := Look.tech_accent(self)
	var tint := (m["colour"] as Color).lightened(0.25).lerp(accent, 0.8)
	var plate := FcHudGlance.Ink.c(self, &"plate")
	var hex := _hexagon(at, r)
	hex.resize(6)
	draw_colored_polygon(hex, Color(plate, plate.a * alpha))
	draw_polyline(_hexagon(at, r), Color(tint, 0.9 * alpha), 1.5, true)
	draw_polyline(_hexagon(at, r - 4.0), Color(tint, 0.22 * alpha), 1.0, true)
	var ring := age / (IN_SEC * 2.5)
	if ring < 1.0:
		draw_polyline(_hexagon(at, RADIUS + 14.0 * ring), Color(accent, 0.5 * (1.0 - ring) * fade), 1.0, true)
	var icon: Texture2D = m["icon"]
	if icon != null:
		var side := r * 1.1
		draw_texture_rect(icon, Rect2(at - Vector2(side, side) * 0.5, Vector2(side, side)), false, Color(tint.lightened(0.4), alpha))
	var ink := FcHudGlance.Ink.c(self, &"ink")
	var font := Look.tech_font(2)
	var tally := _tally(int(m["medal"]))
	if tally != "":
		var chip := Rect2(at + Vector2(r * 0.55, r * 0.4), Vector2(24.0, 16.0))
		draw_rect(chip, Color(plate, alpha))
		draw_rect(chip, Color(tint, 0.9 * alpha), false, 1.0)
		draw_string(
			font, chip.position + Vector2(0.0, 12.5), "x" + tally, # perf-lint: allow string_build multi-kill medals only
			HORIZONTAL_ALIGNMENT_CENTER,
			chip.size.x, 12, Color(FcHudGlance.Ink.c(self, &"text"), alpha)
		)
	var title := _title(String(m["label"]), false)
	var base := at + Vector2(-90.0, RADIUS + 22.0)
	draw_string_outline(font, base, title, HORIZONTAL_ALIGNMENT_CENTER, 180.0, 13, 5, Color(ink, ink.a * alpha))
	draw_string(font, base, title, HORIZONTAL_ALIGNMENT_CENTER, 180.0, 13, Color(FcHudGlance.Ink.c(self, &"text"), alpha))
	var half := 14.0 * eased
	draw_line(at + Vector2(-half, RADIUS + 29.0), at + Vector2(half, RADIUS + 29.0), Color(accent, 0.8 * alpha), 1.0)

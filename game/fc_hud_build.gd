@tool
extends "fc_hud_overlays.gd"

## Building the HUD: every widget made, named and placed once, before the first frame.
## `fc_hud.gd` above presents them each frame.

const FcThrowMeter := preload("fc_throw_meter.gd")
const FcHudDamageDirs := preload("fc_hud_damage_dirs.gd")
const FcHudControlPoints := preload("fc_hud_control_points.gd")
const FcHudRadar := preload("fc_hud_radar.gd")
const RadarRules := preload("fc_radar_rules.gd")

## The knife throw's power bar under the crosshair: shown only while the aim key winds a throw up.
var throw_bar: GSStatBar = null
var throw_meter := FcThrowMeter.new()
var _throw_fill: float = 0.0
var _touch_hud := false
## The control point row under the portraits: shown only in that layout.
var control_points: FcHudControlPoints = null
## Chevrons toward whoever hurt you.
var damage_dirs: FcHudDamageDirs = null
var radar: FcHudRadar = null
## Whether the pieces stand where a drawn radar puts them.
var _around_radar := false
## How far right and down the radar pushes the points labels.
var _points_shift := Vector2.ZERO


func _build_top() -> void:
	feed = FcHudGlance.KillFeed.new()
	feed.name = "KillFeed"
	_place(feed, Control.PRESET_TOP_RIGHT, Rect2(-470.0, 0.0, 460.0, 170.0))
	_fit_feed()
	feed.lifetime_sec = config.feed_lifetime_sec if config != null else 6.0

	strip = FcHudGlance.TeamStrip.new()
	strip.name = "Scores"
	_place(strip, Control.PRESET_CENTER_TOP, Rect2(-260.0, 0.0, 520.0, 72.0))

	portraits = FcHudGlance.Portraits.new()
	portraits.name = "Portraits"
	_place(portraits, Control.PRESET_CENTER_TOP, Rect2(-270.0, 74.0, 540.0, 80.0))
	portrait_cache = FcHudGlance.PortraitCache.new()
	portrait_cache.name = "PortraitCache"
	add_child(portrait_cache)

	objective_label = _make_label(
		"Objective", Control.PRESET_CENTER_TOP, Vector2(0.0, 154.0)
	)
	carry_label = _make_label("CarryFlag", Control.PRESET_CENTER_TOP, Vector2(0.0, 184.0))
	carry_label.add_theme_font_size_override(&"font_size", 30)
	carry_label.add_theme_color_override(&"font_color", Color(1.0, 0.9, 0.35))
	carry_label.visible = false

	control_points = FcHudControlPoints.new()
	control_points.name = "ControlPoints"
	control_points.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(control_points, Control.PRESET_CENTER_TOP, Rect2(-200.0, 154.0, 400.0, 44.0))
	control_points.visible = false

	radar = FcHudRadar.new()
	_place(radar, Control.PRESET_TOP_RIGHT, Rect2())
	arrange_around_radar()
	resized.connect(arrange_around_radar)


## The player's `radar*` settings, pushed by the client.
func set_radar_settings(settings: Object) -> void:
	# The weapon slots' layout travels with the same settings copy; setting the layout it has does nothing.
	if slots != null:
		slots.set_row(settings.get_string(&"hud_slot_layout", "row") != "stack")
	if radar != null and radar.configure(settings):
		arrange_around_radar()


## Puts the radar in its corner and moves what stood there: the kill feed goes top left under a top right radar, and
## the points and the key list step aside for a top left one.
func arrange_around_radar() -> void:
	if radar == null:
		return
	_around_radar = radar.visible
	var frame := size.max(DESIGN_FRAME)
	var wide := RadarRules.fitted(RadarRules.size_of(radar.shape, radar.height), frame)
	var offset := RadarRules.held(radar.corner, wide, radar.offset, frame)
	_anchor(radar, RadarRules.preset_of(radar.corner), RadarRules.placement(radar.corner, wide, offset))
	radar.restyle()
	var feed_left := radar.visible and radar.corner == &"top_right"
	feed.align_left = feed_left
	if feed_left:
		_anchor(feed, Control.PRESET_TOP_LEFT, Rect2(0.0, 0.0, 460.0, 170.0))
	else:
		_anchor(feed, Control.PRESET_TOP_RIGHT, Rect2(-470.0, 0.0, 460.0, 170.0))
	feed.queue_redraw()
	# A tall bottom left radar reaches the key list as a top left one does.
	var at_hints := radar.corner == &"top_left" or (radar.corner == &"bottom_left" \
			and frame.y - RadarRules.VITALS_HEIGHT - RadarRules.GAP - offset.y - wide.y < frame.y * 0.5 + 26.0)
	var beside := offset.x + wide.x + RadarRules.GAP if radar.visible and at_hints else 0.0
	var below := feed.max_lines * (FcHudGlance.KillFeed.ROW_H + FcHudGlance.KillFeed.ROW_GAP) if feed_left else 0.0
	_points_shift = Vector2(beside if radar.corner == &"top_left" else 0.0, below)
	_anchor(hints, Control.PRESET_CENTER_LEFT, Rect2(maxf(62.0, beside), -170.0, 200.0, 196.0))
	_place_points()


func _dim_radar(cover: Rect2) -> void:
	if radar != null:
		radar.dim_under(cover)


## The points labels, where the radar leaves them; `FcHud` makes them on first use.
func _place_points() -> void:
	pass


## Every widget, placed: the overlays, the crosshair and scope, the bottom corners, and the top row.
func _build_widgets() -> void:
	_touch_hud = GSPlatform.has_touch()
	_build_overlays()

	scope = AwScopeOverlay.new()
	scope.name = "Scope"
	add_child(scope)

	_build_crosshair()

	# Bottom left: health as a thick bar with its number at the end, armour as a thin one
	# under it when there is any. The bars ease and the numbers do not (`GSVitals`).
	vitals = GSVitals.new()
	vitals.name = "Vitals"
	_place(vitals, Control.PRESET_BOTTOM_LEFT, Rect2(0.0, -112.0, 380.0, 104.0))
	vitals.streak_icon = Look.medal_icon("fire")
	vitals.bar_start = 38.0
	vitals.bar_end = 300.0

	# Bottom right: the weapon's name, then `magazine | reserve`.
	ammo = GSAmmoCounter.new()
	ammo.name = "Ammo"
	_place(ammo, Control.PRESET_BOTTOM_RIGHT, Rect2(-300.0, -84.0, 290.0, 70.0))

	# The right edge below 110 px belongs to the client shell's ballot column (`SHELL_COLUMN_TOP`)
	# and this game cannot see when one is open, so the hints sit left and the weapon slots
	# stack up from the ammunition counter (checked with `screenshot.sh --glance --ballot`).
	hints = GSKeyHints.new()
	hints.name = "KeyHints"
	# Seven rows: started high so the last ends above the streak meter's words.
	_place(hints, Control.PRESET_CENTER_LEFT, Rect2(62.0, -170.0, 200.0, 196.0))

	slots = FcHudGlance.WeaponSlots.new()
	slots.name = "Slots"
	_place(slots, Control.PRESET_BOTTOM_RIGHT, Rect2(-170.0, -294.0, 160.0, 202.0))

	# Bottom left, above the health: the bottom centre is where the held weapon's viewmodel is drawn, and the icons covered it.
	abilities = FcHudGlance.AbilityBar.new()
	abilities.name = "Abilities"
	# On a phone the thumbs' cluster (FcTouch.LAYOUT) fills the right edge ~370 units in; the bar sits left of it.
	var abilities_gap: float = preload("fc_touch.gd").CLUSTER_WIDTH if GSPlatform.has_touch() else 0.0
	_place(abilities, Control.PRESET_CENTER_RIGHT, Rect2(-388.0 - abilities_gap, -45.0, 380.0, 90.0))

	# Over the middle: chevrons toward whoever hurt you.
	damage_dirs = FcHudDamageDirs.new()
	damage_dirs.name = "DamageDirs"
	_place(damage_dirs, Control.PRESET_FULL_RECT, Rect2(0.0, 0.0, 0.0, 0.0))

	slide_label = GSKeyPrompt.new()
	slide_label.name = "Prompt"
	_place(slide_label, Control.PRESET_CENTER, ScopeRoom.PROMPT)
	slide_label.visible = false

	throw_bar = GSStatBar.new()
	throw_bar.name = "ThrowMeter"
	throw_bar.max_value = 1.0
	throw_bar.show_text = false
	throw_bar.bar_height = 8.0
	throw_bar.ease_sec = 0.0
	throw_bar.low_fraction = 0.0
	throw_bar.fill_colour = Color(0.95, 0.78, 0.25, 1.0)
	_place(throw_bar, Control.PRESET_CENTER, Rect2(-60.0, 52.0, 120.0, 10.0))
	var _bound := throw_bar.bind(_throw_value)
	throw_bar.visible = false

	_build_top()


## The crosshair, bound to the weapon's spread.
func _build_crosshair() -> void:
	crosshair = GSCrosshair.new()
	crosshair.name = "Crosshair"
	crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	crosshair.fov_degrees = 75.0
	crosshair.length = 7.0
	crosshair.base_gap = 3.0
	crosshair.thickness = 2.0
	# Bound to the weapon's actual spread, so the crosshair opening means something.
	# A crosshair that opens by an arbitrary factor tells the player something
	# confident and wrong about where their shots will go.
	crosshair.bind(_spread_value)
	if _crosshair_hides:
		crosshair.set(&"alive_source", _alive_value)
	add_child(crosshair)


func _throw_value() -> float:
	return _throw_fill


func _spread_value() -> float:
	return player.spread_degrees() if _live() else 0.0


func _alive_value() -> bool:
	return _live() and player.is_alive()


## Adds [param piece] with [param preset]'s anchors and [param rect] as its offsets from
## them. Every piece ignores the mouse: a HUD that takes a click eats the shot.
func _place(piece: Control, preset: Control.LayoutPreset, rect: Rect2) -> void:
	_anchor(piece, preset, rect)
	piece.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Icons drawn smaller than their files: without mipmaps a silhouette's thin parts break up.
	piece.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	add_child(piece)


func _anchor(piece: Control, preset: Control.LayoutPreset, rect: Rect2) -> void:
	piece.set_anchors_preset(preset)
	piece.offset_left = rect.position.x
	piece.offset_top = rect.position.y
	piece.offset_right = rect.end.x
	piece.offset_bottom = rect.end.y

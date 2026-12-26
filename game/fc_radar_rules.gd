## The radar's rules, pure: the player's settings, what a dot's strength is, and where the radar sits. The server's side is the
## `radar_*` rules (`mp_radar*`, fc_radar_cvars.gd); [code]FcGame.SHOW_DEFAULTS[/code] holds their defaults.
extends RefCounted

const SHAPES: Array[StringName] = [&"circle", &"square", &"rectangle"]
const POSITIONS: Array[StringName] = [&"top_right", &"top_left", &"bottom_right", &"bottom_left"]
## A rectangle's width over its height.
const RECT_ASPECT := 1.5
## Pixels between the radar and a HUD piece it stands next to.
const GAP := 10.0
## Room the corner pieces take under a bottom radar: the health bars, and the weapon slots and ammunition counter.
const VITALS_HEIGHT := 112.0
const WEAPONS_WIDTH := 180.0
## Kept clear of the middle: the ability bar stands this far above it, and the control points this far either side.
const MIDDLE_UP := 45.0
const MIDDLE_SIDE := 200.0


static func declare_settings(s: GSSettingsSchema) -> void:
	s.add(GSSettingsDef.boolean(&"radar", true, &"hud")
		.with_description("The radar. A server can turn it off for everyone."))
	s.add(GSSettingsDef.choice(&"radar_shape", &"circle", SHAPES, &"hud")
		.with_description("The radar's shape."))
	s.add(GSSettingsDef.choice(&"radar_position", &"top_right", POSITIONS, &"hud")
		.with_description("The corner the radar sits in."))
	s.add(GSSettingsDef.integer(&"radar_offset_x", 0, 0, 800, &"hud")
		.with_description("Pixels the radar moves in from the side of the screen."))
	s.add(GSSettingsDef.integer(&"radar_offset_y", 0, 0, 500, &"hud")
		.with_description("Pixels the radar moves in from the top or bottom of the screen."))
	s.add(GSSettingsDef.integer(&"radar_size", 200, 120, 360, &"hud")
		.with_description("The radar's height in pixels (the width too, for a circle or a square)."))
	s.add(GSSettingsDef.number(&"radar_zoom", 1.0, 1.0, 3.0, &"hud", 0.1)
		.with_description("Magnifies the radar. 1 shows the whole range the server allows."))
	s.add(GSSettingsDef.number(&"radar_opacity", 1.0, 0.2, 1.0, &"hud", 0.05)
		.with_description("How solid the radar is."))
	s.add(GSSettingsDef.boolean(&"radar_rotate", true, &"hud")
		.with_description("On turns the radar so that ahead of you is up. Off keeps north up and turns your arrow."))


static func size_of(shape: StringName, height: float) -> Vector2:
	return Vector2(roundf(height * RECT_ASPECT) if shape == &"rectangle" else height, height)


## [param size] no larger than a corner of [param frame] has room for, its shape kept.
static func fitted(size: Vector2, frame: Vector2) -> Vector2:
	var k := minf(1.0, minf((frame.x * 0.5 - MIDDLE_SIDE - GAP) / size.x, (frame.y * 0.5 - MIDDLE_UP - GAP) / size.y))
	return (size * k).round()


## [param offset] held so a radar of [param size] stays inside [param frame].
static func held(corner: StringName, size: Vector2, offset: Vector2, frame: Vector2) -> Vector2:
	var room := frame - size
	if corner == &"bottom_right":
		room.x -= WEAPONS_WIDTH
	elif corner == &"bottom_left":
		room.y -= VITALS_HEIGHT + GAP
	return offset.clamp(Vector2.ZERO, room.max(Vector2.ZERO))


## The radar's offsets from [param corner]'s anchors, as [code]FcHudBuild._place[/code] takes them.
static func placement(corner: StringName, size: Vector2, offset: Vector2) -> Rect2:
	var at := Vector2.ZERO
	match corner:
		&"top_left":
			at = offset
		&"bottom_left":
			at = Vector2(offset.x, -size.y - VITALS_HEIGHT - GAP - offset.y)
		&"bottom_right":
			at = Vector2(-size.x - WEAPONS_WIDTH - offset.x, -size.y - offset.y)
		_:
			at = Vector2(-size.x - offset.x, offset.y)
	return Rect2(at, size)


static func preset_of(corner: StringName) -> Control.LayoutPreset:
	match corner:
		&"top_left":
			return Control.PRESET_TOP_LEFT
		&"bottom_left":
			return Control.PRESET_BOTTOM_LEFT
		&"bottom_right":
			return Control.PRESET_BOTTOM_RIGHT
	return Control.PRESET_TOP_RIGHT


## Where [param target] is drawn from the radar's middle, in pixels: up the radar is [param yaw]'s forward (0 is -Z, as
## [code]Vector3.FORWARD.rotated(Vector3.UP, yaw)[/code]).
static func to_radar(eye: Vector3, yaw: float, target: Vector3, pixels_per_metre: float) -> Vector2:
	var d := Vector2(target.x - eye.x, target.z - eye.z)
	return d.rotated(yaw) * pixels_per_metre


## Whether [param at] (from the middle) is inside the radar, [param margin] in from its edge.
static func inside(at: Vector2, half: Vector2, circle: bool, margin: float) -> bool:
	if circle:
		return at.length() <= half.x - margin
	return absf(at.x) <= half.x - margin and absf(at.y) <= half.y - margin


## [param at] brought to the edge along its own direction.
static func clamp_to_edge(at: Vector2, half: Vector2, circle: bool, margin: float) -> Vector2:
	if inside(at, half, circle, margin):
		return at
	if circle:
		return at.normalized() * (half.x - margin)
	var k := maxf(absf(at.x) / maxf(half.x - margin, 1.0), absf(at.y) / maxf(half.y - margin, 1.0))
	return at / maxf(k, 0.0001)


## 1 above, -1 below, 0 on the viewer's floor. [param band] 0 or less never splits floors.
static func floor_of(dy: float, band: float) -> int:
	if band <= 0.0 or absf(dy) <= band:
		return 0
	return 1 if dy > 0.0 else -1


## A shot's dot, [param age] seconds after it: solid, then fading over the last [param fade] of [param linger].
static func shot_strength(age: float, linger: float, fade: float) -> float:
	if age >= linger:
		return 0.0
	if fade <= 0.0:
		return 1.0
	return clampf((linger - age) / fade, 0.0, 1.0)

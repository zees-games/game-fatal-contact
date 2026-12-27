@tool
## The tag over a remote player's head: when it shows, where it hangs and what it is told.
extends "fc_player_ammo.gd"

## gs-sim's `GSSimRemoteRender`: a frame's remote bodies (their turns, held guns, anim gates and figure motion) in one call per stage,
## between [method open_render_batch] and [method close_render_batch]. It visits only the bodies with something to do; one with nothing
## changed since its last frame stays armed there (`crowd_step`) until a change hands it back to [method present].
static var _render: RefCounted = null
## Whether a render batch is open this frame.
static var _render_open: bool = false

## Not `FcPaths`: fc_player_body.gd, further down this chain, already declares that name.
const _TagPaths := preload("fc_paths.gd")
const _TagLoops := preload("fc_side_loops.gd")
const _SELF_PATH := "res://game/fc_nameplate_view.gd"

## The gs-sim render stages, made on first use; null with a library that lacks them.
static func _render_native() -> RefCounted:
	if _render == null and GSSim.has(&"remote_render"):
		_render = ClassDB.instantiate(&"GSSimRemoteRender")
	return _render

## Builds a tag and frees it, so the loading screen's warm-up compiles the bar's shader before the first hit.
static func warm_health_tag() -> void:
	GSHealthTag.new().free()


## gs-sim's `GSSimNameTags`: judges, hovers, fades and places every remote player's tag in one [method step_name_tags] a frame. A client's
## alone, made with the first body it watches; null, with one error logged, when the library lacks it: then no tag is drawn.
static var _names: Object = null
static var _names_asked: bool = false
static var _tell := Callable()
## [method tell_tag_rules]'s lists, kept between calls: the modes, the numbers, and what only changes how a tag is drawn.
static var _tag_modes := PackedInt64Array()
static var _tag_numbers := PackedFloat64Array()
static var _tag_look: Array[Variant] = []
## Whether [member _names] watches this body.
var _tag_watched: bool = false
## Whether a game script replaces a rule of this body's tag, so gs-sim asks it: -1 until asked, once a body.
var _tag_own_rules: int = -1
## What [method _tag_shown] decided for a body with its own rules.
var _shown_bar: bool = false
var _shown_named: bool = false
var _shown_opacity: float = 1.0
## Whether [member _health_tag] takes a bar style; an older gs-ui's does not.
var _tag_styled: bool = false
## Whether that body was hurt less than HEALTH_TAG_SEC ago, as gs-sim keeps it.
var _tag_hurt: bool = false


## The tag stage, made and told the rules on first use.
static func make_name_tags() -> Object:
	if not _names_asked:
		_names_asked = true
		_names = _TagLoops.make_native(&"GSSimNameTags", &"step")
		_tell = _tell_tag
		_tag_modes.resize(8)
		_tag_numbers.resize(11)
		_tag_look.resize(8)
		tell_tag_rules()
	return _names


## Hands gs-sim the rules of [code]fc_name_tag_rules.gd[/code]. Call it after changing one; an unchanged set costs nothing further.
# hot-script: rules every TAG_SYNC_FRAMES and when a rule changes.
static func tell_tag_rules() -> void:
	if _names == null:
		return
	var walls := TagRules.through_walls_on()
	_tag_modes[0] = TagRules.client_bars
	_tag_modes[1] = TagRules.server_bars
	_tag_modes[2] = TagRules.client_names
	_tag_modes[3] = TagRules.server_names
	_tag_modes[4] = TagRules.enemy_bar_mode
	_tag_modes[5] = TagRules.enemy_name_mode
	_tag_modes[6] = int(TagRules.show_team_names)
	_tag_modes[7] = TagRules.occluder_mask
	_tag_numbers[0] = TagRules.hover_hold
	_tag_numbers[1] = TagRules.hover_fade
	_tag_numbers[2] = TagRules.hover_range
	_tag_numbers[3] = TagRules.tag_height
	_tag_numbers[4] = TagRules.team_offset_y
	_tag_numbers[5] = TagRules.WALLS_OPACITY_FLOOR if walls else 0.0
	_tag_numbers[6] = TagRules.tag_scale
	_tag_numbers[7] = TagRules.screen_scale_min
	_tag_numbers[8] = TagRules.screen_scale_max
	_tag_numbers[9] = TagRules.fade_start
	_tag_numbers[10] = TagRules.fade_end
	_tag_look[0] = TagRules.bar_colour_mode
	_tag_look[1] = TagRules.enemy_colour
	_tag_look[2] = TagRules.team_bar_width
	_tag_look[3] = TagRules.team_bar_height
	_tag_look[4] = TagRules.team_bar_style
	_tag_look[5] = walls
	_tag_look[6] = TagRules.bar_tone(true)
	_tag_look[7] = TagRules.bar_tone(false)
	if not _names.set_rules(_tag_modes, _tag_numbers, hash(_tag_look)):
		GSLog.error("fc.native", "GSSimNameTags refused the name tag rules")


## Every remote player's tag for this frame, once the camera and the bodies stand where they are drawn. None over a killcam's replay.
# native-twin: GSSimNameTags.step
static func step_name_tags(camera: Camera3D, delta: float) -> void:
	if _names == null:
		return
	var lap := FcFrameProbe.lap_start()
	_names.step(delta, camera, not FcKillPov.is_replay_camera(camera), TagRules.viewer_id, TagRules.viewer_team,
		FcPlayerTunables.stand_height_m(), _tell)
	FcFrameProbe.lap(&"r_tag", lap)


## Puts this body's tag in gs-sim's hands, from the first frame it is drawn as somebody else's.
func bind_name_tag() -> void:
	_tag_watched = true
	if make_name_tags() == null:
		return
	if _tag_own_rules < 0:
		_tag_own_rules = 1 if GSNativeHooks.overridden(self, load(_TagPaths.rebase(_SELF_PATH)) as Script,
			PackedStringArray(["_tag_shown", "_under_cursor", "_tag_distance_fade"]), "name tag rules") else 0
	_names.add(self, _own_tag if _tag_own_rules == 1 else Callable())


## Takes the tag back, when this machine starts looking through the body.
func clear_name_tag() -> void:
	_tag_watched = false
	if _names != null:
		_names.remove(self)
	if _health_tag != null:
		_health_tag.visible = false


## Draws [param body]'s tag, made on first need, and returns it. gs-sim calls it only when what the tag shows changed or its bar is easing.
# hot-script: hud what a tag draws; gs-sim says when.
static func _tell_tag(body: Node3D, frac: float, bar: bool, named: bool, friend: bool, opacity: float, tag_scale: float, delta: float) -> Node3D:
	return body._draw_tag(frac, bar, named, friend, opacity, tag_scale, delta)


func make_health_tag() -> void:
	_health_tag = GSHealthTag.new()
	_tag_styled = _health_tag.has_method(&"configure")
	add_child(_health_tag)


# hot-script: hud what a tag draws; gs-sim says when.
func _draw_tag(frac: float, bar: bool, named: bool, friend: bool, opacity: float, tag_scale: float, delta: float) -> Node3D:
	if _health_tag == null:
		make_health_tag()
	# An older gs-ui (the shell's) has no such member and draws every plate through walls, and no configure: the classic bar stays.
	if &"friend_through_walls" in _health_tag:
		_health_tag.set(&"friend_through_walls", TagRules.through_walls_on())  # perf-lint: allow dynamic_call the shell's gs-ui may lack the member
	if _tag_styled:
		_health_tag.configure(TagRules.team_bar_width, TagRules.team_bar_height, TagRules.team_bar_style == 1)
	_health_tag.set(&"enemy_plate", TagRules.enemy_colour)  # perf-lint: allow dynamic_call only when something on the tag changed
	var tone := TagRules.bar_tone(friend) if TagRules.bar_colour_mode == &"team" else Color(0, 0, 0, 0)
	_health_tag.update(frac, bar, named, display_name, friend, delta, tone, tag_scale, opacity)
	return _health_tag


## A body whose script replaces one of the three rules below: what gs-sim draws of it, as (1 bar + 2 name, opacity, distance fade).
# hot-script: hook asked only of a body that replaces a rule.
func _own_tag(friend: bool, delta: float, hurt: bool) -> Vector3:
	var camera_now := get_viewport().get_camera_3d()
	_tag_hurt = hurt
	_tag_shown(camera_now, friend, delta)
	return Vector3(float(int(_shown_bar) + 2 * int(_shown_named)), _shown_opacity, _tag_distance_fade(camera_now, friend))


## Override point: what the tag draws this frame into [member _shown_bar], [member _shown_named], [member _shown_opacity]: the player's and the
## server's rules for a team-mate, the server's modes for an enemy.
# hot-script: hook asked only of a body that replaces a rule.
func _tag_shown(camera_now: Camera3D, friend: bool, delta: float) -> void:
	var hovers := not friend and (TagRules.enemy_bar_mode == 1 or TagRules.enemy_name_mode == 1)
	var shown: Vector2 = _names.shown(friend, _tag_hurt, hovers and _under_cursor(camera_now), delta)
	_shown_bar = (int(shown.x) & 1) != 0
	_shown_named = (int(shown.x) & 2) != 0
	_shown_opacity = shown.y


## Override point: whether the camera's crosshair is on this body and nothing solid is in between.
# hot-script: hook asked only of a body that replaces a rule.
func _under_cursor(_camera_now: Camera3D) -> bool:
	return _names.under_cursor(self, body_mesh.global_position if body_mesh != null else global_position, FcPlayerTunables.stand_height_m())


## Override point: the distance fade; a team-mate seen through walls never fades below the floor.
# hot-script: hook asked only of a body that replaces a rule.
func _tag_distance_fade(_camera: Camera3D, friend: bool) -> float:
	return _names.distance_fade(self, friend)

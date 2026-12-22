@tool
## The crowd's calls beside the thinning (fc_player_state.gd): which bodies follow their side's body, and who writes the drawn feet.
extends "fc_nameplate_view.gd"

## `cl_remote_follow_events`: the pass runs only after a side, a body or [member FcTeamBodies.version] changed ([member follow_dirty]),
## so a frame where nothing did loops over nobody; false asks every body every frame.
static var follow_events: bool = true
## The body count and [member FcTeamBodies.version] the last settled pass saw.
static var _follow_seen := Vector2i(-1, -1)

## `cl_remote_follow_native`: a pass that does run is judged by gs-sim (`GSSimPresentLod.follow_changes`, with [member present_native]).
## Off by default: on 32 bodies (release build) the script loop costs 2 us and this 6 us, two script members read back per body.
static var follow_native: bool = false

## `cl_drawn_feet_native`: gs-sim writes the lag pass's drawn feet ([method FcNetBridge.draw_frame]); false loops in script. Neither
## runs while gs-sim's interpolator keeps the draws itself (`cl_interp_lean`, the default); this only matters with that off.
## Off by default: on 32 bodies (release build) the script loop costs 12 us and write_feet 22 us (four members read back per body).
static var feet_native: bool = false

## Lets every one of [param bodies] follow its side's body ([method follow_team_body]). Natively only the bodies whose
## (team, [member FcTeamBodies.version]) differs from the one they were judged for are called, which is all the script
## test lets through; the dead and meshless ones it lets through are still declined by `follow_team_body` itself.
static func follow_team_bodies(bodies: Array) -> void:  # perf-lint: allow untyped_array follow_changes takes the plain VarArray FcClient already holds
	var seen := Vector2i(bodies.size(), FcTeamBodies.version)
	if follow_events and not follow_dirty and seen == _follow_seen:
		return
	if follow_native and _crowd_lod != null and _crowd_lod.has_method(&"follow_changes"):  # perf-lint: allow dynamic_call only on a frame something changed
		for i: int in _crowd_lod.follow_changes(bodies, FcTeamBodies.version):
			bodies[i].follow_team_body()
	else:
		for body in bodies:
			body.follow_team_body()
	if not follow_events:
		return
	# A dead body declines until its next life, so the pass stays due while one is left unjudged. A meshless one is due again when built.
	var left := false
	for body in bodies:
		if body.body_mesh != null and body._team_judged != Vector2i(body.team, FcTeamBodies.version):
			left = true
			break
	follow_dirty = left
	_follow_seen = seen

## The rules [method _wake_tags] last saw: the viewer's id and side and the enemy modes, then the hover's hold and fade.
static var _tag_rules := Vector4i.ZERO
static var _tag_times := Vector2.ZERO
## The judge the quiet tags are watched by, and whether its library can.
static var _tag_watcher: int = 0
static var _tag_watcher_ready: bool = false
## Metres added around a body for the wake test: the drawn mesh may stand a little off the node gs-sim read.
const TAG_WAKE_SLACK := 1.5

## Wakes the quiet tags of [param bodies] (those of this frame's [method classify_crowd]) that the look line may touch. False when nobody
## watches them: every presented body then works its tag out.
func _wake_tags(bodies: Array) -> bool:  # perf-lint: allow untyped_array the plain VarArray FcClient already holds
	if not native_tag_quiet or not gather_native or not _crowd_gathers or not is_inside_tree():
		return false
	var rules := Vector4i(TagRules.viewer_id, TagRules.viewer_team, TagRules.enemy_bar_mode, TagRules.enemy_name_mode)
	var times := Vector2(TagRules.hover_hold, TagRules.hover_fade)
	var watcher := _crowd_lod.get_instance_id()
	if watcher != _tag_watcher:
		_tag_watcher = watcher
		_tag_watcher_ready = _crowd_lod.has_method(&"wake_tags")  # perf-lint: allow dynamic_call once per judge
		_tag_epoch += 1
	if not _tag_watcher_ready:
		return false
	if rules != _tag_rules or times != _tag_times:
		_tag_rules = rules
		_tag_times = times
		_tag_epoch += 1
		_crowd_lod.forget_tags()
	var camera_now := _camera_now()
	if camera_now == null:
		return true
	_read_view(camera_now)
	var half := FcPlayerTunables.stand_height_m() * 0.5
	for i: int in _crowd_lod.wake_tags(_view_eye, _view_forward, half, half + TagRules.BODY_RADIUS + TAG_WAKE_SLACK, TagRules.hover_range):
		if bodies[i]._tag_quiet > 0:
			bodies[i]._tag_quiet = 0
	return true

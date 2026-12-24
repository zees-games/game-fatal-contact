@tool
## The tag over a remote player's head: when it shows, where it hangs and what it is told.
extends "fc_player_ammo.gd"

## The log channel a render parity mismatch is reported on (the parity suites count mismatches themselves).
const RENDER_PARITY_CHANNEL := "fc.render_parity"
## `cl_native_r_held`, `cl_native_r_tag`, `cl_native_r_anim`, `cl_native_r_gate`: a frame's remote held-gun gates, name-tag placements, figure motion
## and anim gates in one gs-sim `GSSimRemoteRender` call per stage (between [method open_render_batch] and [method close_render_batch]). Same answers;
## off, or without the class, each body draws them itself.
static var remote_pipeline_native: bool = true
static var native_r_held: bool = true
static var native_r_tag: bool = true
static var native_r_anim: bool = true
static var native_r_gate: bool = true
## `cl_native_r_due`: the held-gun and anim gates answer only the bodies with something to do (`held_due`, `rest`), so the script no longer visits
## every body to apply them. Off, or with a library that lacks them, every queued body is visited.
static var native_r_due: bool = true
## `cl_native_r_rows`: a remote body with nothing changed since its last frame stays armed in gs-sim (`crowd_step`), which presents it
## whole and names only the ones with a clip step, a tail or a tag to look at. Any change hands the body back to [method present].
static var native_r_rows: bool = true
## `cl_native_r_pose`: every remote body mesh's turn (`_pose_body`'s basis and its skip test) in one gs-sim call.
## On by default: at 127 bots it saved 0.05 ms of math (the basis writes cost the same either way). 0 turns each body in script.
static var native_r_pose: bool = true
## `cl_native_r_parity`: with a native stage on, also work out the script's answer for every batched body and compare
## ([member render_parity_compared], [member render_parity_mismatches], by stage). For the parity suite; costs both paths.
static var render_parity: bool = false
## With [member render_parity], leaves settled tags to gs-sim (cl_native_r_tag_steady) and compares each of them to the script's answer; off,
## render parity keeps every tag on the per-body placement that r_tag compares.
static var render_parity_steady: bool = false
## The bodies whose tag gs-sim has settled, by instance id, kept only for that comparison.
static var _steady_watched := {}
static var render_parity_compared := {&"r_held": 0, &"r_tag": 0, &"r_anim": 0, &"r_gate": 0, &"r_pose": 0, &"r_rest": 0, &"r_tag_steady": 0}
static var render_parity_mismatches := {&"r_held": 0, &"r_tag": 0, &"r_anim": 0, &"r_gate": 0, &"r_pose": 0, &"r_rest": 0, &"r_tag_steady": 0}
static var _render: RefCounted = null
## Whether a render batch is open this frame, and which stages it batches (resolved once at the open).
static var _render_open: bool = false
static var _batch_held: bool = false
static var _batch_tag: bool = false
static var _batch_anim: bool = false
static var _batch_gate: bool = false
static var _batch_pose: bool = false
static var _batch_due: bool = false
## Whether the library's render stages have the anim gate (`gate`, gs-sim after v0.2.44): -1 until probed, once.
static var _render_has_gate: int = -1
## Whether the library's render stages have the body turn (`pose`, gs-sim after 897aecd): -1 until probed, once.
static var _render_has_pose: int = -1
## Whether the library's render stages answer only the bodies with work (`held_due`, `rest`): -1 until probed, once.
static var _render_has_due: int = -1
## Whether the library keeps settled bodies as rows (`crowd_step`): -1 until probed, once.
static var _render_has_rows: int = -1
## Whether the library can take a tag over from the script's placement (`adopt_tag`): -1 until probed, once.
static var _render_has_adopt: int = -1
## This process frame's camera, read once for every body rather than per tag.
static var _frame_camera: Camera3D = null
static var _frame_camera_at: int = -1
## The camera's eye, look and replay flag as every tag of an open render batch reads them. The local body's own present
## moves the camera part way through the batch, so it clears [member _view_read] and the next tag reads them again.
static var _view_read: bool = false
static var _view_eye := Vector3.ZERO
static var _view_forward := Vector3.FORWARD
static var _view_replay: bool = false
## Whether the first render batch of this process has logged which native stages run.
static var _render_said: bool = false
## The tags queued for this frame's one placement call, with what they are placed from.
static var _q_tags: Array[Node3D] = []
static var _q_tag_bodies: Array[Node3D] = []
static var _q_tag_at := PackedVector3Array()
static var _q_tag_scales := PackedFloat64Array()
static var _q_tag_eye := Vector3.ZERO
static var _q_tag_basis := Basis.IDENTITY
## The parity answers worked out in script for the queued tags: a code each and twelve floats per code 1.
static var _q_tag_expect := PackedInt32Array()
static var _q_tag_n := 0

## Whether the script placed this tag since the native stage last did ([method _place_health_tag]): the next native
## placement takes it over with the script's record ([member _tag_xf], [member _tag_eye], [member _tag_placed]).
var _tag_by_script: bool = false

## `cl_remote_tag_quiet_native`: an enemy's tag that shows nothing and is drawn on hover only is left alone until gs-sim says the look line comes
## near the body (`GSSimPresentLod.wake_tags`); off, or with a library that lacks it, every presented body works its tag out. Same tags either way.
static var native_tag_quiet: bool = true
## The rules the quiet tags were judged by: a change of them starts a new epoch, in which no tag is quiet yet. Never below 1.
static var _tag_epoch: int = 1
## The epoch this body's tag went quiet in: 0 woken, -1 not quiet. And the side the body had then.
var _tag_quiet: int = -1:
	set(value):
		if value == _tag_quiet:
			return
		_tag_quiet = value
		if _row_armed and _render != null:
			_render.crowd_tag(get_instance_id(), value)
var _tag_quiet_team: int = -1

## `cl_native_r_tag_steady`: a settled tag is sized, faded and placed in gs-sim every frame (`GSSimRemoteRender.step_tags`) and the script leaves it
## alone until its body's health, side or name changes, or its distance shows or hides it. Off, or with a library that lacks it, each is worked out here.
static var native_tag_steady: bool = true
## Whether this frame's render batch leaves steady tags to gs-sim, and whether a body has had one so far.
static var _batch_steady: bool = false
static var _steady_seen: bool = false
## The rules the steady tags were settled by: a change of them starts a new epoch, in which no tag is steady yet. Never below 1.
static var _steady_epoch: int = 1
static var _steady_rules: int = 0
## Whether the library can step the settled tags (`step_tags`), and whether gs-ui can fade a tag alone (`fade`): -1 until probed, once.
static var _render_has_steady: int = -1
## Whether gs-sim has `GSSimRemoteRender.keep_tag`, probed once a process.
static var _tag_has_floor: int = -1
static var _tag_has_fade: int = -1
## The epoch this body's tag settled in (0: not settled), and what the body was then.
var _tag_steady: int = 0
var _tag_steady_team: int = -1
var _tag_steady_max: float = 0.0
var _tag_steady_name: String = ""

## What [method _tag_shown] decided, written in place of a fresh array per body per frame.
var _shown_bar: bool = false
var _shown_named: bool = false
var _shown_opacity: float = 1.0
## What the tag that draws this frame draws with: whether it is near enough, its faded opacity and where it hangs.
var _shown_drawn: bool = false
var _drawn_opacity: float = 0.0
var _drawn_at: Vector3 = Vector3.ZERO

## Whether gs-sim's `GSSimTagJudge` may decide the tags of a batch; off, the script does.
static var native_tag_judge: bool = true
static var _judge: RefCounted = null
## Whether a game script replaces a rule of this body's tag, which keeps it on the script path: -1 until asked, once a body.
var _tag_own_rules: int = -1
## Not `FcPaths`: fc_player_body.gd, further down this chain, already declares that name.
const _TagPaths := preload("fc_paths.gd")
const _SELF_PATH := "res://game/fc_nameplate_view.gd"

## The camera of this process frame's viewport, read once a frame for every body.
func _camera_now() -> Camera3D:
	var frame := Engine.get_process_frames()
	if frame != _frame_camera_at or not is_instance_valid(_frame_camera):
		_frame_camera_at = frame
		_frame_camera = get_viewport().get_camera_3d()
	return _frame_camera

## Reads [param camera_now] into the `_view_*` members, once per render batch; outside one, on every call.
func _read_view(camera_now: Camera3D) -> void:
	if _render_open and _view_read:
		return
	_look_through(camera_now)

# hot-script: once a render batch.
func _look_through(camera_now: Camera3D) -> void:
	_view_read = true
	_view_replay = FcKillPov.is_replay_camera(camera_now)
	if camera_now != null:
		_view_eye = camera_now.global_position
		_view_forward = -camera_now.global_basis.z
	if _judge != null:
		_judge.look_from(camera_now != null, _view_eye, _view_forward)

## The gs-sim render stages, made on first use; null with a library that lacks them.
static func _render_native() -> RefCounted:
	if _render == null and GSSim.has(&"remote_render"):
		_render = ClassDB.instantiate(&"GSSimRemoteRender")
	return _render

## Whether the gs-sim render stages can run the anim gate, probed once a process: an older library has the stages
## without it, and the script gates every body.
static func _render_gate_ready() -> bool:
	if _render_has_gate < 0:
		_render_has_gate = 1 if ClassDB.class_has_method(&"GSSimRemoteRender", &"gate") else 0  # perf-lint: allow dynamic_call probed once a process
	return _render_has_gate == 1

## Whether the gs-sim render stages can turn the body meshes, probed once a process (an older library lacks `pose`).
static func _render_pose_ready() -> bool:
	if _render_has_pose < 0:
		_render_has_pose = 1 if ClassDB.class_has_method(&"GSSimRemoteRender", &"pose") else 0  # perf-lint: allow dynamic_call probed once a process
	return _render_has_pose == 1

## Whether the gs-sim render stages can answer only the bodies with work, probed once a process (an older library lacks `rest`).
static func _render_due_ready() -> bool:
	if _render_has_due < 0:
		_render_has_due = 1 if ClassDB.class_has_method(&"GSSimRemoteRender", &"rest") else 0  # perf-lint: allow dynamic_call probed once a process
	return _render_has_due == 1

## Whether the gs-sim render stages keep settled bodies as rows, probed once a process (an older library lacks `crowd_step`).
static func _render_rows_ready() -> bool:
	if _render_has_rows < 0:
		_render_has_rows = 1 if ClassDB.class_has_method(&"GSSimRemoteRender", &"crowd_step") else 0  # perf-lint: allow dynamic_call probed once a process
	return _render_has_rows == 1

## Whether the gs-sim tag stage can take a tag over from the script (`adopt_tag`), probed once a process.
static func _render_adopt_ready() -> bool:
	if _render_has_adopt < 0:
		_render_has_adopt = 1 if ClassDB.class_has_method(&"GSSimRemoteRender", &"adopt_tag") else 0  # perf-lint: allow dynamic_call probed once a process
	return _render_has_adopt == 1

## Whether this frame's batch leaves settled tags to gs-sim. A change of any rule a tag is drawn by takes every tag back. Off with
## [member render_parity], which compares the per-body placement, unless [member render_parity_steady] compares these.
static func _open_steady() -> bool:
	if not native_tag_steady or not _batch_tag or (render_parity and not render_parity_steady):
		return false
	if not _render_steady_ready():
		return false
	var rules := hash([  # perf-lint: allow alloc once a frame, for every tag
		TagRules.client_names, TagRules.client_bars, TagRules.server_names, TagRules.server_bars, TagRules.viewer_id, TagRules.viewer_team,
		TagRules.bar_colour_mode, TagRules.tag_height, TagRules.enemy_colour, TagRules.enemy_bar_mode,
		TagRules.enemy_name_mode, TagRules.team_offset_y, TagRules.team_bar_width, TagRules.team_bar_height, TagRules.team_bar_style,
		TagRules.show_team_names, TagRules.through_walls_on(), TagRules.hover_hold, TagRules.hover_fade, TagRules.hover_range, TagRules.occluder_mask,
		TagRules.tag_scale, TagRules.screen_scale_min, TagRules.screen_scale_max, TagRules.fade_start, TagRules.fade_end])
	if rules != _steady_rules:
		_steady_rules = rules
		_steady_epoch += 1
		_render.drop_tags()
		_tell_judge()
	return true

## Whether the library can step the settled tags, probed once a process (an older one lacks `step_tags`).
# hot-script: probed once a process, then one compare a frame.
static func _render_steady_ready() -> bool:
	if _render_has_steady < 0:
		_render_has_steady = 1 if ClassDB.class_has_method(&"GSSimRemoteRender", &"step_tags") else 0
	return _render_has_steady == 1

## Hands the tag rules to gs-sim's judge, made here on first use.
# hot-script: runs only when a tag rule changed.
static func _tell_judge() -> void:
	if _judge == null and GSSim.has(&"tag_judge"):
		_judge = ClassDB.instantiate(&"GSSimTagJudge")
	if _judge == null:
		return
	var modes := PackedInt64Array([TagRules.client_bars, TagRules.server_bars, TagRules.client_names, TagRules.server_names,  # perf-lint: allow alloc only when a rule changed
		TagRules.enemy_bar_mode, TagRules.enemy_name_mode, int(TagRules.show_team_names), TagRules.occluder_mask])
	var numbers := PackedFloat64Array([TagRules.hover_hold, TagRules.hover_fade, TagRules.hover_range, TagRules.tag_height, TagRules.team_offset_y,  # perf-lint: allow alloc only when a rule changed
		TagRules.WALLS_OPACITY_FLOOR if TagRules.through_walls_on() else 0.0,
		TagRules.tag_scale, TagRules.screen_scale_min, TagRules.screen_scale_max, TagRules.fade_start, TagRules.fade_end])
	if not _judge.set_rules(modes, numbers):
		_judge = null

## Whether gs-sim judges this body's tag this frame: inside a batch that settled the rules, with none of them replaced by a game script.
# hot-script: asks for overrides once a body, then compares.
func _judged_native() -> bool:
	if not _batch_steady or _judge == null or not native_tag_judge:
		return false
	if _tag_own_rules < 0:
		_tag_own_rules = int(GSNativeHooks.overridden(self, load(_TagPaths.rebase(_SELF_PATH)) as Script,
			PackedStringArray(["_tag_shown", "_under_cursor", "_tag_distance_fade"]), "name tag rules"))  # perf-lint: allow alloc once a body
	return _tag_own_rules == 0

## What the rules show of this body's tag, how faded, how large and where, into the `_shown_*` and `_drawn_*` members.
# hot-script: one gs-sim call a tag that is neither settled nor quiet.
func _judge_tag(camera_now: Camera3D, friend: bool, delta: float) -> void:
	_read_view(camera_now)
	var bits: int = 0
	_shown_opacity = 1.0
	if health.alive and health.max_health > 0.0 and not _view_replay:
		bits = _judge.judge(self, body_mesh, friend, _hurt_age < HEALTH_TAG_SEC, _hover_age, delta, FcPlayerTunables.stand_height_m())
		if not friend:
			_hover_age = _judge.hover_age()
			_shown_opacity = _judge.shown_opacity()
	_shown_bar = bits & 1 != 0
	_shown_named = bits & 2 != 0
	_shown_drawn = bits & 4 != 0
	if _shown_drawn:
		_drawn_opacity = _judge.opacity()
		_tag_draw_scale = _judge.scale()
		_drawn_at = _judge.at()

## [method _judge_tag] without gs-sim.
# hot-script: the fallback of the native judge.
func _judge_tag_script(camera_now: Camera3D, friend: bool, delta: float) -> void:
	_tag_shown(camera_now, friend, delta)
	_drawn_opacity = _shown_opacity
	if (_shown_bar or _shown_named) and camera_now != null and TagRules.fade_end > 0.0:
		_drawn_opacity *= _tag_distance_fade(camera_now, friend)
	_shown_drawn = (_shown_bar or _shown_named) and _drawn_opacity > 0.003
	if not _shown_drawn:
		return
	# Over the body as drawn, which an offline bot's is between ticks (`interpolate_body`).
	var over := body_mesh.global_position if body_mesh != null else global_position
	_drawn_at = over + Vector3(0.0, TagRules.tag_height + (TagRules.team_offset_y if friend else 0.0), 0.0)
	_tag_draw_scale = TagRules.distance_scale(TagRules.tag_scale, camera_now.global_position.distance_to(_drawn_at) if camera_now != null else 0.0)

## Whether this body's tag is settled and nothing it draws changed since, so this present leaves it to [method _step_steady_tags].
func _tag_rests() -> bool:
	if _tag_steady != _steady_epoch or health == null or health.health != _last_health or not health.alive \
			or health.max_health != _tag_steady_max or team != _tag_steady_team or display_name != _tag_steady_name:
		return false
	var camera_now := _camera_now()
	if camera_now == null:
		return false
	_read_view(camera_now)
	if _view_replay:
		return false
	_steady_seen = true
	return true

## Leaves this body's tag to gs-sim from here on, when no hit or hover is still playing on it. [param wanted]: the rules show it;
## [param drawn]: its distance does too. A tag the rules hide has nothing to step and is only skipped.
# hot-script: runs only when a tag settles after a change.
func _settle_tag(friend: bool, wanted: bool, drawn: bool, opacity: float) -> void:
	if not _batch_steady or _hurt_age < HEALTH_TAG_SEC or not health.alive or health.max_health <= 0.0 or _view_replay:
		return
	if not friend and (TagRules.enemy_bar_mode == 1 or TagRules.enemy_name_mode == 1):
		return
	if body_mesh != null and not body_mesh.is_visible_in_tree():
		return
	if wanted:
		var lift := TagRules.tag_height + (TagRules.team_offset_y if friend else 0.0)
		var floored := friend and TagRules.through_walls_on()
		# A gs-sim without keep_tag would fade the tag out past the floor: the script keeps placing it then.
		if floored and _tag_has_floor < 0:
			_tag_has_floor = 1 if ClassDB.class_has_method(&"GSSimRemoteRender", &"keep_tag") else 0
		if floored and _tag_has_floor == 0:
			return
		_render.watch_tag(self, body_mesh, _health_tag, lift, opacity, drawn)
		if floored:
			_render.keep_tag(get_instance_id(), TagRules.WALLS_OPACITY_FLOOR)
		if render_parity:
			_steady_watched[get_instance_id()] = lift
	_tag_steady = _steady_epoch
	_tag_steady_team = team
	_tag_steady_max = health.max_health
	_tag_steady_name = display_name

## Sizes, fades and places every settled tag in one gs-sim call. The script hears only of the tags whose opacity changed and of those that
## must appear or disappear, which it works out again (and queues for the placement that follows).
static func _step_steady_tags() -> void:
	if not is_instance_valid(_frame_camera):
		return
	var look := PackedFloat64Array([TagRules.tag_scale, TagRules.screen_scale_min, TagRules.screen_scale_max, TagRules.fade_start, TagRules.fade_end])  # perf-lint: allow alloc once a frame, for every tag
	var ids: PackedInt64Array = _render.step_tags(_frame_camera.global_position, _frame_camera.global_basis.orthonormalized(), look)
	if ids.is_empty():
		if render_parity:
			_compare_steady_tags(ids)
		return
	var faded: PackedFloat64Array = _render.faded_tags()
	for i in ids.size():
		var body = instance_from_id(ids[i])  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if body == null:
			continue
		if not body.is_inside_tree():
			body._tag_steady = 0
		elif is_nan(faded[i]) or not _tag_fades(body._health_tag):
			body._present_health_tag(0.0)
		else:
			body._tag_opacity = faded[i]
			body._health_tag.fade(faded[i])
			ids[i] = 0   # still settled: compared below with the rest
	if render_parity:
		_compare_steady_tags(ids)

## Render parity's r_tag_steady: every tag gs-sim just stepped against the script's own size, fade and transform for it. [param redone] are the
## bodies the script worked out again this frame, whose tags the per-body placement compares.
# hot-script: the debug comparison of the native pass, not the game's path.
static func _compare_steady_tags(redone: PackedInt64Array) -> void:
	var eye := _frame_camera.global_position
	var screen := _frame_camera.global_basis.orthonormalized()
	for id: int in _steady_watched.keys():
		var body = instance_from_id(id)  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if body == null or not body.is_inside_tree() or body._tag_steady != _steady_epoch:
			_steady_watched.erase(id)
			continue
		if redone.has(id):
			continue
		var tag: Node3D = body._health_tag
		var opacity := TagRules.distance_opacity(eye.distance_to(body.global_position))
		if body.see_through:
			opacity = maxf(opacity, TagRules.WALLS_OPACITY_FLOOR)
		if tag == null or not tag.visible:
			if not _parity_count(&"r_tag_steady", opacity <= 0.003):
				GSLog.warn(RENDER_PARITY_CHANNEL, "render parity r_tag_steady", {"body": str(body.get_path()), "hidden": true, "script_opacity": opacity})  # perf-lint: allow all a render parity mismatch only
			continue
		var over: Vector3 = body.body_mesh.global_position if body.body_mesh != null else body.global_position
		var at := over + Vector3(0.0, _steady_watched[id], 0.0)
		var got := tag.global_transform
		var want := got
		if (eye - at).is_zero_approx():
			want.origin = at
			body._tag_placed = false
		elif not (body._tag_placed and eye == body._tag_eye and at == body._tag_xf.origin and got == body._tag_xf):
			# (A tag still where it was left stays there while the camera only turns, in script too: its shader faces the screen.)
			# Written and read back, so both answers went through the tag's parent the same way; the script's record of the tag follows it.
			tag.global_transform = Transform3D(screen.scaled_local(Vector3.ONE * TagRules.distance_scale(TagRules.tag_scale, eye.distance_to(at))), at)
			want = tag.global_transform
			body._tag_xf = want
			body._tag_eye = eye
			body._tag_placed = true
		if not _parity_count(&"r_tag_steady", got == want and body._tag_opacity == opacity):
			GSLog.warn(RENDER_PARITY_CHANNEL, "render parity r_tag_steady", {"tag": str(tag.get_path()), "native": got, "script": want, "native_opacity": body._tag_opacity, "script_opacity": opacity, "eye": eye})  # perf-lint: allow all a render parity mismatch only

## Whether gs-ui's tag has `fade` (after API level 37), probed once a process: without it a fading tag is worked out in script.
static func _tag_fades(tag: GSHealthTag) -> bool:
	if _tag_has_fade < 0:
		_tag_has_fade = 1 if tag.has_method(&"fade") else 0  # perf-lint: allow dynamic_call probed once a process
	return _tag_has_fade == 1

## Zeroes the parity counters.
static func reset_render_parity() -> void:
	for k: StringName in render_parity_compared:
		render_parity_compared[k] = 0
		render_parity_mismatches[k] = 0

## Counts one render parity comparison of [param stage]; false on a mismatch, which the caller then describes.
static func _parity_count(stage: StringName, same: bool) -> bool:
	render_parity_compared[stage] += 1
	if not same:
		render_parity_mismatches[stage] += 1
	return same

## Builds a tag and frees it, so the loading screen's warm-up compiles the bar's shader before the first hit.
static func warm_health_tag() -> void:
	GSHealthTag.new().free()

## What the tag draws this frame into [member _shown_bar], [member _shown_named], [member _shown_opacity]: nothing for a dead body, a replay camera or a hidden mesh,
## the player's and the server's rules for a team-mate, the server's modes for an enemy.
func _tag_shown(camera_now: Camera3D, friend: bool, delta: float) -> void:
	# A replay camera shows a past moment: the live world's tags would hang over it, and a body
	# the replay hides (the killer's own, at the lens) has no head to float over.
	_read_view(camera_now)
	var show := health.alive and health.max_health > 0.0 and not _view_replay
	show = show and (body_mesh == null or body_mesh.is_visible_in_tree())
	_shown_opacity = 1.0
	if not show:
		_shown_bar = false
		_shown_named = false
		return
	var hurt := _hurt_age < HEALTH_TAG_SEC
	if friend:
		_shown_bar = TagRules.shows(TagRules.client_bars, TagRules.server_bars, true, false, hurt)
		_shown_named = TagRules.shows(TagRules.client_names, TagRules.server_names, true, false, false) and TagRules.show_team_names
		return
	# An enemy: the server's own modes (never / on hover / always) inside the ceilings of the masks. The cursor ray
	# runs only when a mode is "hover"; the reveal then lingers and fades with the age since the cursor left.
	var hover_mode := TagRules.enemy_bar_mode == 1 or TagRules.enemy_name_mode == 1
	if hover_mode and _under_cursor(camera_now):
		_hover_age = 0.0
	elif hover_mode:
		_hover_age += delta
	var linger := TagRules.hover_opacity(_hover_age) if hover_mode else 0.0
	var hovered := linger > 0.0
	var bar := TagRules.enemy_shows(TagRules.enemy_bar_mode, hovered) \
		and TagRules.shows(TagRules.client_bars, TagRules.server_bars, false, true, true)
	var named := TagRules.enemy_shows(TagRules.enemy_name_mode, hovered) \
		and TagRules.shows(TagRules.client_names, TagRules.server_names, false, true, true)
	var steady := (bar and TagRules.enemy_bar_mode >= 2) or (named and TagRules.enemy_name_mode >= 2)
	_shown_bar = bar
	_shown_named = named
	_shown_opacity = 1.0 if steady else linger


## The tag over a remote player's head: their name and a health bar, each drawn when the player's setting and
## the server's rule both allow it (see [code]fc_name_tag_rules.gd[/code]), facing the camera.
func _present_health_tag(delta: float) -> void:
	if health == null:
		return

	var now := health.health
	if _tag_quiet >= 0:
		# Back from being quiet: the health lost meanwhile is not a hit to show now.
		_tag_quiet = -1
		_last_health = now
		_hurt_age = HEALTH_TAG_SEC
	if _tag_steady != 0:
		_tag_steady = 0
		_render.drop_tag(get_instance_id())
	if _last_health >= 0.0 and now < _last_health - 0.01:
		_hurt_age = 0.0
	_last_health = now
	_hurt_age += delta

	var camera_now := _camera_now()
	var friend := TagRules.is_teammate(player_id, team)
	if _judged_native():
		_judge_tag(camera_now, friend, delta)
	else:
		_judge_tag_script(camera_now, friend, delta)
	var bar := _shown_bar
	var named := _shown_named
	var opacity := _drawn_opacity
	if not _shown_drawn:
		_hide_health_tag(friend, bar or named)
		return

	if _health_tag == null:
		_health_tag = GSHealthTag.new()
		add_child(_health_tag)
	_tell_through_walls()
	if _batch_tag and camera_now != null and _health_tag.is_inside_tree():
		_queue_health_tag(_drawn_at, camera_now)
	else:
		_place_health_tag(_drawn_at, camera_now)
	var tone := TagRules.bar_tone(friend) if TagRules.bar_colour_mode == &"team" else Color(0, 0, 0, 0)
	var frac := now / health.max_health
	# Told again only when something it draws changed or its bar is still easing: the update writes four shader
	# parameters and the label every call, which is the same picture frame after frame for a settled tag.
	var tag_scale := _tag_draw_scale
	var settled := (
		_tag_told and frac == _tag_frac and bar == _tag_bar and named == _tag_named and friend == _tag_friend
		and tag_scale == _tag_scale and opacity == _tag_opacity and tone == _tag_tone and display_name == _tag_name
		and TagRules.enemy_colour == _tag_enemy
		and _health_tag.shown_fraction == clampf(frac, 0.0, 1.0) and _health_tag.trail_fraction == _health_tag.shown_fraction
		and _health_tag.visible
	)
	if settled:
		if not _tag_by_script:
			_settle_tag(friend, true, true, opacity)
		return
	# Older gs-ui builds (the shell's) have no configure: the classic bar stays.
	if _health_tag.has_method(&"configure"):
		_health_tag.configure(TagRules.team_bar_width, TagRules.team_bar_height, TagRules.team_bar_style == 1)
	_tag_enemy = TagRules.enemy_colour
	_health_tag.set(&"enemy_plate", _tag_enemy)  # perf-lint: allow dynamic_call only when something on the tag changed
	_health_tag.update(frac, bar, named, display_name, friend, delta, tone, _tag_draw_scale, opacity)
	_tag_told = true
	_tag_frac = frac
	_tag_bar = bar
	_tag_named = named
	_tag_friend = friend
	_tag_tone = tone
	_tag_scale = tag_scale
	_tag_opacity = opacity
	_tag_name = display_name
	# Its bar at rest too: from here only the camera and the body move it.
	if not _tag_by_script and _health_tag.shown_fraction == clampf(frac, 0.0, 1.0) and _health_tag.trail_fraction == _health_tag.shown_fraction:
		_settle_tag(friend, true, true, opacity)


## The distance fade; a team-mate seen through walls never fades below the floor.
# hot-script: arithmetic for the tags told by script; gs-sim fades a settled one.
func _tag_distance_fade(camera: Camera3D, friend: bool) -> float:
	var faded := TagRules.distance_opacity(camera.global_position.distance_to(global_position))
	return maxf(faded, TagRules.WALLS_OPACITY_FLOOR) if friend and TagRules.through_walls_on() else faded


## Tells the tag the through-walls switch. An older gs-ui has no such member and draws every plate through walls.
# hot-script: one compare for a tag told by script; written only when the switch changed.
func _tell_through_walls() -> void:
	var want := TagRules.through_walls_on()
	if &"friend_through_walls" in _health_tag and _health_tag.get(&"friend_through_walls") != want:  # perf-lint: allow dynamic_call the shell's gs-ui may lack the member
		_health_tag.set(&"friend_through_walls", want)  # perf-lint: allow dynamic_call only when the switch changed
		_tag_told = false


## Hides the tag. An enemy's is left to the crowd stage until something it watches changes; the rest may settle.
func _hide_health_tag(friend: bool, wanted: bool) -> void:
	if _health_tag != null:
		_health_tag.visible = false
	_tag_told = false
	# The native stage drops a tag it has not placed for a while (gs-sim's TAG_KEEP calls), so a tag hidden that
	# long came back with no record there and was written where the script's record left it in place: on showing
	# again it starts from the script's record, as a tag the script placed does.
	_tag_by_script = true
	if _tags_watched and not friend and TagRules.enemy_bar_mode < 2 and TagRules.enemy_name_mode < 2 \
			and TagRules.hover_opacity(_hover_age) <= 0.0:
		_hover_age = 999.0
		_tag_quiet = _tag_epoch
		_tag_quiet_team = team
		_crowd_lod.watch_tag(get_instance_id())
	else:
		_settle_tag(friend, wanted, false, 0.0)


## The tag at [param at], turned to [param camera_now] as [method GSHealthTag.face] turns it, in one transform write: a position
## then a look_at was three (position, transform, scale), each carried down to the bar and the label. Nothing is written when
## the tag is where it was left and the camera has not moved, which is the same picture.
func _place_health_tag(at: Vector3, camera_now: Camera3D) -> void:
	_tag_by_script = true
	if camera_now == null or not _health_tag.is_inside_tree():
		_health_tag.global_position = at
		_tag_placed = false
		return
	var eye := camera_now.global_position
	if _tag_placed and eye == _tag_eye and at == _tag_xf.origin and _health_tag.global_transform == _tag_xf:
		return
	var to_eye := eye - at
	if to_eye.is_zero_approx():
		_health_tag.global_position = at
		_tag_placed = false
		return
	# Parallel to the screen, not turned to face the eye: facing the eye slants a tag that is off to the side or
	# above the camera (the owner's footage, "Hollow" skewed), and a tag the screen sees square cannot lean.
	var xf := Transform3D(camera_now.global_basis.orthonormalized().scaled_local(Vector3.ONE * _tag_draw_scale), at)
	_health_tag.global_transform = xf
	_tag_xf = _health_tag.global_transform
	_tag_eye = eye
	_tag_placed = true


## Queues the tag at [param at] for this frame's one native placement ([method _place_queued_tags]), in place of
## [method _place_health_tag]. With parity on, the script's own answer is worked out first, without writing it. The
## queues keep their size between frames (written by index, cut to the count at the call): a steady crowd allocates nothing.
func _queue_health_tag(at: Vector3, camera_now: Camera3D) -> void:
	# A tag the script placed meanwhile: the native record of it is stale, so the stage starts from the script's.
	if _tag_by_script:
		_tag_by_script = false
		if _render_adopt_ready():
			_render.adopt_tag(_health_tag, _tag_xf, _tag_eye, _tag_placed)
	var i := _q_tag_n
	if i == 0:
		_q_tag_eye = camera_now.global_position
		_q_tag_basis = camera_now.global_basis.orthonormalized()
	_q_tag_n += 1
	if _q_tags.size() < _q_tag_n:
		_q_tags.resize(_q_tag_n)
		_q_tag_bodies.resize(_q_tag_n)
		_q_tag_at.resize(_q_tag_n)
		_q_tag_scales.resize(_q_tag_n)
		_q_tag_expect.resize(_q_tag_n)
	_q_tags[i] = _health_tag
	_q_tag_bodies[i] = self
	_q_tag_at[i] = at
	_q_tag_scales[i] = _tag_draw_scale

## Places every queued tag in one gs-sim call. With parity on, compares each to the script's answer and keeps the script's
## own record of the tag ([member _tag_xf]) as [method _place_health_tag] would have. A wrong-sized answer (an error the
## extension already printed) places the frame's tags in script.
static func _place_queued_tags() -> void:
	var n := _q_tag_n
	if n == 0:
		return
	_q_tag_n = 0
	if _q_tags.size() != n:
		_q_tags.resize(n)
		_q_tag_bodies.resize(n)
		_q_tag_at.resize(n)
		_q_tag_scales.resize(n)
		_q_tag_expect.resize(n)
	# The script's answers, worked out here rather than at the queue: GSHealthTag.update, which runs between the queue and
	# this call, sets the tag's scale, which rewrites its transform; the native stage sees that write, and so does this.
	if render_parity:
		for i in n:
			var body = _q_tag_bodies[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
			var at := _q_tag_at[i]
			var code := 1
			if body._tag_placed and _q_tag_eye == body._tag_eye and at == body._tag_xf.origin and _q_tags[i].global_transform == body._tag_xf:
				code = 0
			elif (_q_tag_eye - at).is_zero_approx():
				code = 2
			_q_tag_expect[i] = code
	var codes: PackedInt32Array = _render.place_tags(_q_tags, _q_tag_at, _q_tag_scales, _q_tag_eye, _q_tag_basis)
	if codes.size() != n:
		for i in n:
			var body = _q_tag_bodies[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
			if is_instance_valid(body) and is_instance_valid(_frame_camera):
				body._place_health_tag(_q_tag_at[i], _frame_camera)
	elif render_parity:
		var written: PackedFloat32Array = _render.written_transforms()
		var w := 0
		for i in n:
			var body = _q_tag_bodies[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
			var tag: Node3D = _q_tags[i]
			var code := codes[i]
			var same := code == _q_tag_expect[i]
			var was_placed: bool = body._tag_placed
			var was_at: Vector3 = body._tag_xf.origin
			if code == 1:
				var xf := Transform3D(_q_tag_basis.scaled_local(Vector3.ONE * _q_tag_scales[i]), _q_tag_at[i])
				# Twelve floats: the basis rows, then the origin; a Basis is built from its columns.
				var got := Transform3D(Basis(
					Vector3(written[w], written[w + 3], written[w + 6]),
					Vector3(written[w + 1], written[w + 4], written[w + 7]),
					Vector3(written[w + 2], written[w + 5], written[w + 8])),
					Vector3(written[w + 9], written[w + 10], written[w + 11]))
				same = same and got == xf
				w += 12
				body._tag_xf = tag.global_transform
				body._tag_eye = _q_tag_eye
				body._tag_placed = true
			elif code == 2:
				body._tag_placed = false
			if not _parity_count(&"r_tag", same):
				GSLog.warn(RENDER_PARITY_CHANNEL, "render parity r_tag", {"tag": str(tag.get_path()), "code": code, "script": _q_tag_expect[i], "placed": was_placed, "at": _q_tag_at[i], "was_at": was_at, "now_at": tag.global_position, "eye": _q_tag_eye})  # perf-lint: allow all a render parity mismatch only
	# Freed bodies must not be kept alive (or read) by a queue slot.
	for i in n:
		_q_tags[i] = null
		_q_tag_bodies[i] = null


## Whether the camera's crosshair is on this body and nothing solid is in between, from the view [method _read_view] read.
func _under_cursor(camera_now: Camera3D) -> bool:
	if camera_now == null:
		return false
	var eye := _view_eye
	var forward := _view_forward
	var feet := body_mesh.global_position if body_mesh != null else global_position
	var height := FcPlayerTunables.stand_height_m()
	# Nearly every body is nowhere near the crosshair. No point of one is further than its height from its feet, so feet
	# further than that and the body's radius from the look line cannot be hit, and the full test is skipped.
	var to_feet := feet - eye
	var along := to_feet.dot(forward)
	var reach := height + TagRules.BODY_RADIUS + 0.01
	if to_feet.length_squared() - along * along > reach * reach:
		return false
	if not TagRules.ray_hits_body(eye, forward, feet, height, TagRules.hover_range):
		return false
	if TagRules.occluder_mask == 0 or not is_inside_tree():
		return true
	var query := PhysicsRayQueryParameters3D.create(eye, feet + Vector3(0.0, height * 0.6, 0.0), TagRules.occluder_mask)
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


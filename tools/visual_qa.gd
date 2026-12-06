extends GSGameVisualQaCapture

## FC's visual QA capture for the horde monsters (npcs/) and the 20 avatar bodies (`avatar_<part>`, the document's BODIES): each idles, walks and runs a circle on the default stage, seen from the victim's eye (an avatar: first person free, the eye is a close front-left three-quarter view), behind-right and the front, at 60 fps.
## The loop and the checklist are gs-game's docs/visual-qa.md; the weapons and the player's own locomotion are tools/anim_review.gd (docs/anim-review.md). A monster's figure animates from how far its body moves (`auto_animate`), so a clip moves the body at that pace.
##   bash tools/visual_qa_shot.sh [--only grunt,brute] [--clips walk,run]; bash tools/visual_qa_shot.sh --only avatar_kenney_a,avatar_scout --clips walk,run,sprint,crouch_walk,jump

## The monster roster is the game's own: one npcs/fc_<kind>.tscn per kind (the scene matrix preset globs the same files).
const NPC_DIR := "res://npcs/"
const NPC_PREFIX := "fc_"
## Metres per second for each clip: the horde's walk and run pace; attack, hit and death stand still and drive the figure.
const PACE := {"idle": 0.0, "walk": 1.4, "run": 4.4, "attack": 0.0, "hit": 0.0, "death": 0.0}
## A head or crest is filmed on one body (the first), standing; the item is `head_<id>` or `crest_<id>`.
const HEAD_PREFIX := "head_"
const CREST_PREFIX := "crest_"
## Seconds between swings and flinches in the attack and hit clips.
const REPEAT := 1.0
## The share of frames that must show the asked-for clip before the clip counts as played.
const PLAYED_SHARE := 0.5
const CIRCLE_RADIUS := 3.0
const AVATAR_PREFIX := "avatar_"
## An avatar's clips: ground speed (m/s) and the motion the figure is told. FC's walk, run mid-point and sprint.
const AVATAR_CLIPS := {
	"idle": [0.0, {}], "walk": [2.6, {}], "run": [4.2, {}], "sprint": [6.0, {"sprinting": true}],
	"crouch_walk": [1.8, {"crouched": true}], "jump": [4.2, {"on_floor": false, "vertical": 3.0}],
}
const FcAvatars := preload("../game/fc_avatars.gd")
const FcPlayerTunables := preload("../game/fc_player_tunables.gd")
const FcPlayerBody := preload("../game/fc_player_body.gd")

var _fig: GSHumanoidFigure = null

## Frames a moving clip is driven before frame 0, at negative times along the same path: a figure that animates from its body's motion
## (`auto_animate`) stands in its idle for its first few frames, and foot_slide would judge that start-up as a foot dragging.
const LEAD_IN_FRAMES := 30
## Frames a freshly spawned monster that stands still (idle, attack, hit, death) runs before frame 0: its figure eases out of the build pose
## into the idle over about this long, and recording that settling shows run pops and leg snaps no player ever sees. A bound, not a target:
## the settle is done well inside it (the first swing is not driven until frame 0), and a longer warm-up only waits.
const SETTLE_FRAMES := 45

var _npc: Node3D = null
var _kind := ""
var _last_clip := ""
var _lead_left := 0
var _played := 0
var _frames_seen := 0
var _last_seen := ""
var _lead_clip := ""
## An avatar's jump: this long in the air, then as long standing, so each hop lands and the landing is judged.
const JUMP_AIR := 0.6
const JUMP_PERIOD := 1.2


func _build() -> void:
	super()
	# Far enough back that the feet stay in the behind-right frame all round the circle.
	views.behind_offset = Vector3(1.8, 1.6, 3.0)


## The roster read from the game's npcs/ folder, not named here.
static func kinds() -> PackedStringArray:
	var out := PackedStringArray()
	for file in DirAccess.get_files_at(NPC_DIR):
		var name := file.trim_suffix(".remap")
		if name.begins_with(NPC_PREFIX) and name.ends_with(".tscn"):
			out.append(name.trim_prefix(NPC_PREFIX).trim_suffix(".tscn"))
	out.sort()
	return out


func _items() -> PackedStringArray:
	var out := kinds()
	for part in FcAvatars.BODIES:
		out.append(AVATAR_PREFIX + String(part).trim_prefix("fc_body_"))
	for part in FcAvatars.HEADS:
		out.append(HEAD_PREFIX + String(part).trim_prefix("fc_head_"))
	for part in FcAvatars.CRESTS:
		out.append(CREST_PREFIX + String(part).trim_prefix("fc_crest_"))
	return out


func _is_figure_item(item: String) -> bool:
	return item.begins_with(AVATAR_PREFIX) or item.begins_with(HEAD_PREFIX) or item.begins_with(CREST_PREFIX)


func _clips(item: String) -> PackedStringArray:
	if item.begins_with(HEAD_PREFIX) or item.begins_with(CREST_PREFIX):
		return PackedStringArray(["idle"])
	return PackedStringArray(AVATAR_CLIPS.keys() if item.begins_with(AVATAR_PREFIX) else PACE.keys())


func _stage_avatar(item: String, clip: String) -> GSResult:
	if _kind != item:
		if _fig != null:
			_fig.queue_free()
		var key := StringName("arena-player-00000007")
		var avatar := FcAvatars.stock_avatar(key)
		if item.begins_with(HEAD_PREFIX):
			avatar.set_part(FcAvatars.SLOT_HEAD, StringName("fc_head_" + item.trim_prefix(HEAD_PREFIX)))
		elif item.begins_with(CREST_PREFIX):
			avatar.set_part(FcAvatars.SLOT_CREST, StringName("fc_crest_" + item.trim_prefix(CREST_PREFIX)))
		else:
			var part := item.trim_prefix(AVATAR_PREFIX)
			avatar.set_part(FcAvatars.SLOT_BODY, StringName("fc_body_" + part))
			if part.begins_with("kenney_"):
				avatar.set_part(FcAvatars.SLOT_HEAD, StringName("fc_head_" + part))
		_fig = GSHumanoidFigure.new()
		root.add_child(_fig)
		_fig.build(FcAvatars.look_of(avatar, key), FcPlayerTunables.stand_height_m())
		# The player's own figure settings (FcPlayerBody._build_figure): a QA threshold of its own judged a body the game never draws.
		var tunables := FcPlayerTunables.make()
		var mid := tunables.max_speed * (1.0 + tunables.walk_speed_scale) * 0.5
		_fig.set_run_speeds(mid, mid - 0.8)
		_fig.sprint_speed = 6.0
		_fig.set(&"run_clip_max_speed", FcPlayerBody.RUN_CLIP_MAX_SPEED)
		_kind = item
	_fig.position = Vector3(0.0, 0.0, -CIRCLE_RADIUS)
	_fig.rotation = Vector3.ZERO
	_start_lead_in(clip)
	return GSResult.success(clip)


## Drives the clip for [constant LEAD_IN_FRAMES] frames before frame 0, so frame 0 is already in the clip, not
## blending out of the previous clip's last pose.
func _start_lead_in(clip: String) -> void:
	_lead_left = LEAD_IN_FRAMES
	_lead_clip = clip
	if not root.get_tree().process_frame.is_connected(_lead_in):
		root.get_tree().process_frame.connect(_lead_in)


## The capture's cameras count as cameras for the figures' level of detail (GSHumanoidFrames.watchers): a figure only the behind or
## opponent view sees would be stepped as off-screen, skipping frames and catching them up at a multiplied turn cap (a 39.6 deg snap).
func _watch_cameras() -> void:
	for camera in [first_person, views.behind_camera, views.opponent_camera]:
		if camera != null and not GSHumanoidFrames.watchers.has(camera):
			GSHumanoidFrames.watchers.append(camera)


func _stage(item: String, clip: String) -> GSResult:
	_watch_cameras()
	_played = 0
	_frames_seen = 0
	if _is_figure_item(item):
		return _stage_avatar(item, clip)
	# A dead figure stays dead: death and the clip after it get a fresh monster.
	if _npc == null or _kind != item or clip == "death" or _last_clip == "death":
		if _npc != null:
			_npc.queue_free()
		var scene := load("res://npcs/fc_%s.tscn" % item) as PackedScene
		if scene == null:
			return GSResult.fail(GSError.CODE_INVALID, "no npcs/fc_%s.tscn" % item)
		_npc = scene.instantiate() as Node3D
		root.add_child(_npc)
		_kind = item
	_last_clip = clip
	_npc.position = Vector3(0.0, 0.0, -CIRCLE_RADIUS)
	_npc.rotation = Vector3.ZERO
	_lead_left = LEAD_IN_FRAMES if float(PACE[clip]) > 0.0 else 0
	_lead_clip = clip
	if _lead_left > 0 and not root.get_tree().process_frame.is_connected(_lead_in):
		root.get_tree().process_frame.connect(_lead_in)
	return GSResult.success(clip)


func _warmup_frames(item: String, clip: String) -> int:
	if _is_figure_item(item):
		return LEAD_IN_FRAMES + 2
	return LEAD_IN_FRAMES + 2 if float(PACE[clip]) > 0.0 else SETTLE_FRAMES


## One lead-in frame: the body already moving when the recording starts.
func _lead_in() -> void:
	if _lead_left <= 0:
		root.get_tree().process_frame.disconnect(_lead_in)
		return
	_drive(_kind, _lead_clip, -float(_lead_left) / float(fps), 0)
	_lead_left -= 1


func _subject(item: String) -> Node3D:
	return _fig if _is_figure_item(item) else _npc


func _seconds(_item: String, _clip: String) -> float:
	return 3.0


## Where the avatar stands on its circle at [param t] seconds (the centre of the circle's start for a clip that stands still).
func _avatar_at(speed: float, t: float) -> Vector3:
	var angle := speed * t / CIRCLE_RADIUS
	return Vector3(sin(angle), 0.0, -cos(angle)) * CIRCLE_RADIUS


func _drive_avatar(clip: String, t: float) -> void:
	var def: Array = AVATAR_CLIPS[clip]
	var speed: float = def[0]
	var angle := speed * t / CIRCLE_RADIUS
	if speed > 0.0:
		_fig.position = _avatar_at(speed, t)
		_fig.rotation.y = -angle
	# The velocity is the path's own, one frame back to now: the capture drives frame 0 twice at t=0, so the position difference
	# would be 0 there and the clip would start at rate 0.00 (a leg snap into frame 1 no player sees).
	var velocity := (_avatar_at(speed, t) - _avatar_at(speed, t - 1.0 / float(fps))) * float(fps) if speed > 0.0 else Vector3.ZERO
	var motion: Dictionary = (def[1] as Dictionary).duplicate()
	motion["alive"] = true
	motion["speed"] = speed
	motion["velocity"] = velocity
	if clip == "jump":
		var phase := fposmod(t, JUMP_PERIOD)
		var air := phase < JUMP_AIR
		_fig.position.y = 0.9 * sin(phase / JUMP_AIR * PI) if air else 0.0
		motion["on_floor"] = not air
		motion["vertical"] = (3.0 if phase < JUMP_AIR * 0.5 else -3.0) if air else 0.0
	_fig.set_motion(motion)
	_fig.animate(speed, 1.0 / float(fps))


func _grounded(item: String, clip: String, t: float) -> bool:
	return clip != "jump" or not _is_figure_item(item) or fposmod(t, JUMP_PERIOD) >= JUMP_AIR


func _drive(item: String, clip: String, t: float, _frame: int) -> void:
	if _is_figure_item(item):
		_drive_avatar(clip, t)
		# A jump spends half of each period running on the floor between hops: judge the hop only in the air.
		if _grounded(item, clip, t) and clip == "jump":
			return
		_count_played(_fig, clip)
		return
	var speed: float = PACE[clip]
	var person := _npc.get_node_or_null("Figure") as GSHumanoidFigure
	if speed <= 0.0:
		_drive_pose(person, clip, t)
		return
	var angle := speed * t / CIRCLE_RADIUS
	_npc.position = Vector3(sin(angle), 0.0, -cos(angle)) * CIRCLE_RADIUS
	# Faces along the circle (its tangent), as a walker does: facing the centre would be a sidestep.
	_npc.rotation.y = -angle - PI / 2.0
	_count_played(person, clip)


## A monster standing still: idle, or the figure's own attack (a swing after each one ends, [constant REPEAT] apart at the soonest), hit (a flinch) or death.
func _drive_pose(person: GSHumanoidFigure, clip: String, t: float) -> void:
	if person != null and t >= 0.0:
		# A swing or flinch starts again once the last one has ended (REPEAT apart at the soonest), never cut off halfway.
		var due := fposmod(t, REPEAT) < 1.0 / float(fps) and str(person.describe().get("overlay", "")) == ""
		match clip:
			"attack":
				if due:
					person.swing()
			"hit":
				if due:
					person.flinch()
			"death":
				person.set_motion({"alive": false})
	_count_played(person, clip)


## What the figure is playing for [param clip]: the clip itself for locomotion, the overlay for attack and hit, the death clip for death.
## `ual_sprint` and `ual_zombie_walk` count for sprint and walk. A run counts the sprint clip too: the NPC figures run on it
## (FcNpcBody.NPC_RUN_CLIP_MAX_SPEED), since the run clip's flight hovers. A fallback to idle is not the clip.
static func plays(clip_now: String, overlay_now: String, clip: String) -> bool:
	match clip:
		"run":
			return clip_now.contains("run") or clip_now.contains("sprint")
		"attack":
			return overlay_now in ["slash", "stab", "punch"]
		"hit":
			return overlay_now == "hit"
		"death":
			return clip_now == "death"
		"jump":
			return clip_now in ["jump", "fall", "land"]
	return clip_now.contains(clip)


func _count_played(person: GSHumanoidFigure, clip: String) -> void:
	if person == null:
		return
	var d := person.describe()
	_frames_seen += 1
	_last_seen = "%s/%s" % [d.get("clip", ""), d.get("overlay", "")]
	if plays(str(d.get("clip", "")), str(d.get("overlay", "")), clip):
		_played += 1


## Fails a clip the figure did not play for most of its frames (a fallback to idle), and one with no figure to ask.
func _checks(item: String, clip: String, rows: Array[Dictionary]) -> Array[Dictionary]:
	var share := float(_played) / float(maxi(_frames_seen, 1))
	var ok := share >= PLAYED_SHARE and _frames_seen > 0
	# A head or crest is filmed idling: its clip is the body's idle, which is what is asked.
	rows.append({"check": "played", "pass": ok, "value": "%d%%" % roundi(share * 100.0), "limit": "%d%%" % roundi(PLAYED_SHARE * 100.0),
		"note": "frames showing the asked-for clip (%s %s; last seen clip/overlay %s; none seen = no figure)" % [item, clip, _last_seen]})
	return rows


## The victim's eye at the circle's centre, looking at the monster.
func _place_first_person(item: String) -> void:
	if item.begins_with(AVATAR_PREFIX):
		# An avatar has no victim: a close front-left three-quarter view of the whole body (face, hands, grip).
		var turn := Basis(Vector3.UP, _fig.global_rotation.y)
		first_person.global_position = _fig.global_position + turn * Vector3(-0.9, 1.3, -2.0)
		first_person.look_at(_fig.global_position + Vector3(0.0, 0.95, 0.0))
		return
	first_person.global_position = Vector3(0.0, 1.6, 0.0)
	first_person.look_at(_subject(item).global_position + Vector3(0.0, 1.0, 0.0))


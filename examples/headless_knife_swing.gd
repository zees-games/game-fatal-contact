extends GSGameCheckSuite
## The knife's slash as the real client draws it (FC knife burst judge): the offline client, the knife in the first-person arms, one press, every 60
## fps frame measured on a 16:9 view. The judge saw the blade snap 50-60 degrees between two frames and freeze at the bottom edge for 120 ms although
## fc-weapons' lab swing turned it 20 a frame: the lab drew the knife without the arms frame the game draws it in.

const FcPresentation := preload("../game/fc_presentation.gd")
const ViewarmsMatch := preload("viewarms_match.gd")
const ViewarmsScreen := preload("viewarms_screen.gd")

## The most the blade may turn on the screen in one 60 fps frame (degrees).
const SNAP_DEG := 20.0
## The most frames in a row the knife may hold still between its strike and its rest.
const STILL_FRAMES := 2
## Frames sampled after the press: the swing (0.39 s) and its settle.
const FRAMES := 34
## The long hold, and the longest the knife may stay away from rest in it: one swing (0.5 s) and its settle.
const HELD_FRAMES := 120
const MAX_RAISED_FRAMES := 40
## How far the grip may sit from its rest and still be at rest: the idle sway moves it about 0.01 of the screen.
const REST_GRIP := 0.03
## Within this of its rest the swing is over. The idle sway alone moves the grip about 0.01, so 0.01 counted a knife already home as frozen.
const HOME_GRIP := 0.015
## The most the forearm may be nearer the eye than the wrist (FC knife judge: the raised sleeve read 2-3 times the glove's wrist).
const MAX_FLARE := 1.6
## The least the knife hand must travel (metres, in the figure's frame) through one slash seen from outside.
const MIN_HAND_TRAVEL := 0.35
## Worst finger segment, in degrees off the closed grip, a drawn blade hand may show in any frame of a slash.
const MAX_FINGER_OPEN_DEG := 8.0
## The highest the blade tip may reach on the screen (0 is the top edge; the judge saw it cut off).
const TIP_TOP_MIN := 0.03

var _client: Node = null
var _scratch_dir := ""
var _tip_local := Vector3.INF


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_scratch_dir = FcPresentation.use_scratch_settings("headless_knife_swing")
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the knife's slash as the client draws it, frame by frame")
	if not await _until(func() -> bool: return _client.get("player") != null and _client.get("view_arms") != null, 30.0):
		_check(false, "the offline client arms its player")
		_report_sections(0, 0, 1)
		return
	ViewarmsMatch.hold(_client)
	if not await _until(func() -> bool: return bool(_client.call(&"is_ready_to_show")) and ViewarmsMatch.settled(_client), 60.0):
		_check(false, "the loading cover lifts and the match is held")
		_report_sections(0, 0, 1)
		return
	var me = _client.get("player")
	me.health.invulnerable = true
	var _given = me.arsenal.give(&"knife")
	me.arsenal.equip(me.arsenal.catalogue.get_def(&"knife").slot)
	var held := await _until(func() -> bool: return me.arsenal.current() != null and me.arsenal.current().def.id == &"knife" and _holding(), 5.0)
	if not _check(held, "the knife is in the hands"):
		_report_sections(1, 0, 1)
		return
	await _swing("tapped", false)
	await _swing("held", true)
	await _held_long("held", false)
	await _held_long("mashed", true)
	await _hud_steps_aside()
	await _third_person()
	_drop_scratch()
	_report_sections(1, 1, 1)


## One press measured frame by frame: [param held] keeps fire down through the whole swing, as a player (and the real
## match's burst) holds it; otherwise it is let go on the second frame.
func _swing(how: String, held: bool) -> void:
	await _frames(90)
	var angs: Array[float] = []
	var grips: Array[Vector2] = []
	var most := Vector2(-INF, -INF)
	var worst_line := ""
	var flare := 0.0
	var tip_top := INF
	var rest := _shot()
	Input.action_press(&"arena_fire")
	for i in FRAMES:
		await get_tree().process_frame
		if i == 1 and not held:
			Input.action_release(&"arena_fire")
		var s := _shot()
		angs.append(s[0])
		grips.append(s[1])
		var on: Dictionary = ViewarmsScreen.hands(_client, true)
		if (on.most as Vector2).y > most.y:
			worst_line = "frame %d:%s" % [i, on.line]
		most = most.max(on.most)
		var fl := _flare()
		flare = maxf(flare, fl)
		var ty := _tip_y()
		tip_top = minf(tip_top, ty)
	Input.action_release(&"arena_fire")
	print("  knife %s: forearm flare (wrist distance / elbow distance from the eye) %.2f, tip top y %.3f" % [how, flare, tip_top])
	_check(flare <= MAX_FLARE, "%s: the forearm is at most %.1f times nearer the eye than the wrist, so the sleeve does not flare (%.2f)" % [how, MAX_FLARE, flare])
	_check(tip_top >= TIP_TOP_MIN, "%s: the blade tip stays below the top edge of the screen (y %.3f, at least %.2f)" % [how, tip_top, TIP_TOP_MIN])
	var trace := PackedStringArray()
	var snap := 0.0
	var snap_at := 0
	var last: float = rest[0]
	for i in angs.size():
		var d := absf(angs[i] - last)
		if d > snap:
			snap = d
			snap_at = i
		last = angs[i]
		trace.append("%d:%.0f/%.2f,%.2f" % [i, angs[i], grips[i].x, grips[i].y])
	print("  knife %s on screen (frame:angle/grip): rest %.0f " % [how, rest[0]], " ".join(trace))
	var lo := 999.0
	var hi := -999.0
	for a in angs:
		lo = minf(lo, a)
		hi = maxf(hi, a)
	var still := 0
	var longest := 0
	for i in range(snap_at + 1, angs.size()):
		if absf(angs[i] - rest[0]) < 4.0 and grips[i].distance_to(rest[1]) < HOME_GRIP:
			break  # home
		still = still + 1 if absf(angs[i] - angs[i - 1]) < 2.0 and grips[i].distance_to(grips[i - 1]) < 0.006 else 0
		longest = maxi(longest, still)
	_check(hi - lo >= 60.0, "%s: the knife's blade sweeps at least 60 degrees on the screen (%.0f to %.0f)" % [how, lo, hi])
	_check(snap <= SNAP_DEG, "%s: the knife's blade turns at most %.0f degrees on the screen in one 60 fps frame (%.1f at frame %d)" % [how, SNAP_DEG, snap, snap_at],
			"rest %.0f %s" % [rest[0], " ".join(trace)])
	_check(longest <= STILL_FRAMES, "%s: the knife never freezes between its strike and its rest: at most %d still frames in a row (%d)" % [how, STILL_FRAMES, longest])
	_check(ViewarmsScreen.on_screen(most), "%s: the knife hand stays on the screen through the swing (x %.2f, y %.2f)" % [how, most.x, most.y], worst_line)


## The body the outside cameras film: one press of the knife must play the slash on the player's own figure and its hand
## must travel (FC knife judge, dm_box ffa: the outside body never showed the swing).
func _third_person() -> void:
	await _frames(90)
	var me = _client.get("player")
	var fig = me.get("figure")
	if not _check(fig != null, "third person: the player has a figure the outside cameras draw"):
		return
	# The outside cameras film the whole body; in first person the shoulders are shrunk away, so the hand has no arm to move it.
	me.set("third_person", true)
	await _frames(30)
	for pace in ["standing", "running"]:
		if pace == "running":
			Input.action_press(&"gs_fps_forward")
			await _frames(45)
		var slashed := false
		var open_deg := 0.0
		var lo := Vector3(INF, INF, INF)
		var hi := -lo
		Input.action_press(&"arena_fire")
		for i in FRAMES:
			await get_tree().process_frame
			if i == 1:
				Input.action_release(&"arena_fire")
			slashed = slashed or String(fig.get("overlay")) == "slash"
			var skel: Skeleton3D = fig.call(&"skeleton")
			var bone := skel.find_bone("Middle1.R")
			var at: Vector3 = (fig as Node3D).global_transform.affine_inverse() * (skel.global_transform * skel.get_bone_global_pose(bone)).origin
			lo = lo.min(at)
			hi = hi.max(at)
			open_deg = maxf(open_deg, _finger_open_deg(fig, skel))
		Input.action_release(&"arena_fire")
		var travel := (hi - lo).length()
		print("  knife third person %s: slash overlay %s, hand travel %.2f m" % [pace, slashed, travel])
		_check(slashed, "third person %s: one press plays the slash on the figure" % pace)
		_check(open_deg <= MAX_FINGER_OPEN_DEG, "third person %s: both hands stay closed round the grip through the slash, no splayed fingers (worst %.1f deg off it, limit %.0f)" % [pace, open_deg, MAX_FINGER_OPEN_DEG])
		_check(travel >= MIN_HAND_TRAVEL, "third person %s: the knife hand travels at least %.2f m in the slash (%.2f)" % [pace, MIN_HAND_TRAVEL, travel])
	Input.action_release(&"gs_fps_forward")


## FC knife judge round 5: the C/Space tiles and the prompt were drawn over the raised blade. While a swing plays neither is shown.
func _hud_steps_aside() -> void:
	await _frames(90)
	var view := _client.get("view_model") as AwViewModel
	var hud: Control = _client.get("hud")
	var swinging := 0
	var drawn := 0
	Input.action_press(&"arena_fire")
	for i in 40:
		await get_tree().process_frame
		if i == 1:
			Input.action_release(&"arena_fire")
		# The HUD is presented before the press starts the swing in the same frame: the first frames still have the blade at rest.
		if view.swing_playing() and (view.get(&"_pose") as Object).call(&"action_fraction") >= 0.1:
			swinging += 1
			if (hud.get("abilities") as Control).visible or (hud.get("slide_label") as Control).visible:
				drawn += 1
	Input.action_release(&"arena_fire")
	_check(swinging >= 10, "hud: a swing plays for several frames (%d)" % swinging)
	_check(drawn == 0, "hud: the ability tiles and the prompt are hidden on every frame of a swing (%d of %d drawn)" % [drawn, swinging])


## Fire held for two seconds, as a player does (FC knife judge, tdm_default: the knife parked raised for 1.25 s under held
## fire): the blade is back at rest between swings, not raised for longer than one swing, and it rests before the hold ends.
func _held_long(how: String, mash: bool) -> void:
	await _frames(90)
	var rest := _shot()
	var away: Array[bool] = []
	var trace := PackedStringArray()
	Input.action_press(&"arena_fire")
	for _i in HELD_FRAMES:
		await get_tree().process_frame
		if mash:
			if _i % 2 == 0:
				Input.action_release(&"arena_fire")
			else:
				Input.action_press(&"arena_fire")
		var s := _shot()
		trace.append("%d:%.0f" % [_i, s[0]])
		away.append(absf(s[0] - rest[0]) >= 4.0 or (s[1] as Vector2).distance_to(rest[1]) >= REST_GRIP)
	Input.action_release(&"arena_fire")
	var run := 0
	var longest := 0
	var up := 0
	for a in away:
		run = run + 1 if a else 0
		longest = maxi(longest, run)
		up += 1 if a else 0
	print("  knife %s trace (frame:angle, rest %.0f): %s" % [how, rest[0], " ".join(trace)])
	print("  knife %s %d frames: raised %d, longest raised run %d" % [how, HELD_FRAMES, up, longest])
	_check(longest <= MAX_RAISED_FRAMES, "%s: the knife is raised for at most %d frames in a row under held fire (%d)" % [how, MAX_RAISED_FRAMES, longest])
	_check(mash or up * 2 <= HELD_FRAMES, "%s: the knife rests at least half of a two second hold (raised %d of %d frames)" % [how, up, HELD_FRAMES])


## [the blade's angle on a 16:9 screen (0 up, positive leaning right), the firing hand on the screen].
func _shot() -> Array:
	var view := _client.get("view_model") as AwViewModel
	var weapon: Node3D = view.get(&"_weapon")
	var art: AwWeaponVisual = view.get(&"_art")
	var camera: Camera3D = _client.get("player").camera
	var held: GSPlayerViewArms = (_client.get("view_arms") as Node3D).get(&"arms")
	var hand: Vector3 = held.hands()[0].global_position
	var box := AwModelCache.bounds(art.model_path)
	if _tip_local == Vector3.INF:
		_tip_local = _blade_tip(box, weapon.global_transform.affine_inverse() * hand)
	var tip := weapon.global_transform * _tip_local
	var g := _scr(camera, hand)
	var d := _scr(camera, tip) - g
	return [rad_to_deg(atan2(d.x * 16.0 / 9.0, -d.y)), g]


## The blade's tip in the weapon's own space, chosen once at rest and then carried rigidly: the middle of the box's end face along its
## longest side, the end away from the hand. The farthest corner from the hand flipped between corners as the hand slid on the grip
## and read as a 36 degree snap of a blade that had not turned.
static func _blade_tip(box: AABB, hand_local: Vector3) -> Vector3:
	var axis := box.get_longest_axis_index()
	var c := box.get_center()
	var tip := c
	tip[axis] = box.end[axis] if absf(box.end[axis] - hand_local[axis]) > absf(box.position[axis] - hand_local[axis]) else box.position[axis]
	return tip


## The wrist's distance from the eye over the lower arm's: how much nearer the forearm draws than the glove, so how far the sleeve flares.
func _flare() -> float:
	var arms: GSPlayerViewArms = (_client.get("view_arms") as Node3D).get(&"arms")
	var camera: Camera3D = _client.get("player").camera
	var sk := arms.arms().find_children("*", "Skeleton3D", true, false)
	if sk.is_empty():
		return 0.0
	var skel := sk[0] as Skeleton3D
	var lo := skel.find_bone("LowerArm.R")
	var wr := skel.find_bone("Middle1.R")
	if lo < 0 or wr < 0:
		return 0.0
	var eye := camera.global_position
	var a := (skel.global_transform * skel.get_bone_global_pose(lo).origin).distance_to(eye)
	var b := (skel.global_transform * skel.get_bone_global_pose(wr).origin).distance_to(eye)
	return b / maxf(a, 0.001)


## The blade tip's height on the screen (0 the top edge).
func _tip_y() -> float:
	var view := _client.get("view_model") as AwViewModel
	var weapon: Node3D = view.get(&"_weapon")
	if _tip_local == Vector3.INF:
		return 1.0
	return _scr(_client.get("player").camera, weapon.global_transform * _tip_local).y


func _scr(cam: Camera3D, p: Vector3) -> Vector2:
	var l := cam.global_transform.affine_inverse() * p
	var t := tan(deg_to_rad(cam.fov) * 0.5)
	var depth := maxf(-l.z, 0.001)
	return Vector2(0.5 + 0.5 * l.x / depth / (t * 16.0 / 9.0), 0.5 - 0.5 * l.y / depth / t)


func _holding() -> bool:
	var arms: Node3D = _client.get("view_arms")
	return arms != null and bool(arms.call(&"holding"))


func _drop_scratch() -> void:
	var abs_dir := ProjectSettings.globalize_path(_scratch_dir)
	for f in DirAccess.get_files_at(abs_dir):
		var _gone := DirAccess.remove_absolute(abs_dir.path_join(f))
	var _removed := DirAccess.remove_absolute(abs_dir)


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())


## The worst finger segment of either hand, in degrees off the blade's closed grip; 360 when the figure has no grip to measure.
func _finger_open_deg(fig: Object, skel: Skeleton3D) -> float:
	var arms = fig.get("arms")
	if arms == null:
		return 360.0
	var bones: PackedInt32Array = arms.get("_fist_bones")
	var pose: Array = arms.get("_fist_pose")
	if bones.size() < 10 or pose.size() != bones.size():
		return 360.0
	var worst := 0.0
	for i in bones.size():
		worst = maxf(worst, rad_to_deg(skel.get_bone_pose_rotation(bones[i]).angle_to(pose[i])))
	return worst


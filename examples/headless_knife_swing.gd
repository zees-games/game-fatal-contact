extends GSGameCheckSuite
## The knife's slash as the real client draws it (FC knife burst judge, 2026-12-18): the offline client, the knife in the
## first-person arms, one press, every 60 fps frame measured on a 16:9 view. The judge saw the blade snap 50-60 degrees
## between two frames and freeze at the bottom edge for 120 ms although fc-weapons' lab swing turned it 20 a frame: the
## lab drew the knife without the arms frame the game draws it in. Stepped at 60 fps (FIXED_FPS in game.sh).
##   godot --headless --fixed-fps 60 --path . res://examples/headless_knife_swing.tscn

const FcPresentation := preload("../game/fc_presentation.gd")
const ViewarmsMatch := preload("viewarms_match.gd")
const ViewarmsScreen := preload("viewarms_screen.gd")

## The most the blade may turn on the screen in one 60 fps frame (degrees).
const SNAP_DEG := 20.0
## The most frames in a row the knife may hold still between its strike and its rest.
const STILL_FRAMES := 2
## Frames sampled after the press: the swing (0.39 s) and its settle.
const FRAMES := 34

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
	Input.action_release(&"arena_fire")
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
		if absf(angs[i] - rest[0]) < 4.0 and grips[i].distance_to(rest[1]) < 0.01:
			break  # home
		still = still + 1 if absf(angs[i] - angs[i - 1]) < 2.0 and grips[i].distance_to(grips[i - 1]) < 0.006 else 0
		longest = maxi(longest, still)
	_check(hi - lo >= 60.0, "%s: the knife's blade sweeps at least 60 degrees on the screen (%.0f to %.0f)" % [how, lo, hi])
	_check(snap <= SNAP_DEG, "%s: the knife's blade turns at most %.0f degrees on the screen in one 60 fps frame (%.1f at frame %d)" % [how, SNAP_DEG, snap, snap_at],
			"rest %.0f %s" % [rest[0], " ".join(trace)])
	_check(longest <= STILL_FRAMES, "%s: the knife never freezes between its strike and its rest: at most %d still frames in a row (%d)" % [how, STILL_FRAMES, longest])
	_check(ViewarmsScreen.on_screen(most), "%s: the knife hand stays on the screen through the swing (x %.2f, y %.2f)" % [how, most.x, most.y], worst_line)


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

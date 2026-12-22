extends GSGameCheckSuite
## Your own body in first person through a jump tap, standing and walking up the dm_box stairs, takeoff to landing and the frames after it: the legs stay off screen at level pitch and the body keeps its height under the eye. Landing on a tread, the eye eases up its step and dips while the feet are already on it; the body must sink with the eye, or the knee and shoe come up in front of it (nightly anim-review-knife-1: the navy slab on the knife sheet's landing frames).
const FcPlayer := preload("../game/fc_player.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcAvatars := preload("../game/fc_avatars.gd")
const TICK_RATE := 66
const FPS := 60
## tan of the half view angle the camera shows at fov 100: legs inside it are on screen.
const CONE_Y := 1.19
const CONE_X := 1.19

var _me: FcPlayer
var _cmd: GSFpsCommand = null
var _tick := 0
var _rows: Array = []
var _record := false
var _mode := 2
var _pitch := 0.0
var _walk := 0.0

func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()

func _process(delta: float) -> void:
	if _me == null:
		return
	_me.present_own_body(GSPlayerViewRules.BODY_FULL if _mode == 2 else GSPlayerViewRules.BODY_LEGS)
	_me.present(delta)
	if _record:
		_rows.append(_sample())

func _physics_process(_d: float) -> void:
	if _me != null and _cmd != null:
		_me.simulate_tick(_tick, 1.0 / float(TICK_RATE), _cmd, GSWeaponCommand.new())
		_tick += 1

func _sample() -> Dictionary:
	var cam := _me.camera
	var inv := cam.global_transform.affine_inverse()
	var sk: Skeleton3D = _me.figure.skeleton()
	var bones := Dictionary()
	for n in ["Hips", "UpperLeg.L", "LowerLeg.L", "Foot.L", "UpperLeg.R", "LowerLeg.R", "Foot.R", "Spine", "Chest", "Head"]:
		var i := sk.find_bone(n)
		if i >= 0:
			bones[n] = inv * (sk.global_transform * GSHumanoidIk.global_pose(sk, i).origin)
	return {"eye": cam.global_position, "pos": _me.controller.state.position, "body": _me.body_mesh.global_position, "bones": bones, "mode": _me.controller.state.mode, "vis": _me.body_mesh.visible, "fp": _me.figure.first_person}

## What a jump tap shows of the legs at level pitch: the worst frame's count of leg bones inside the view cone, and how far the body drifts from the eye (height of the eye over the body, min to max).
func _measure(rows: Array) -> Dictionary:
	var seen := 0
	var lo := 99.0
	var hi := -99.0
	for r in rows:
		var h: float = r["eye"].y - r["body"].y
		lo = minf(lo, h)
		hi = maxf(hi, h)
		for n in r["bones"]:
			if n in ["Spine", "Chest", "Head", "Hips"]:
				continue
			var v: Vector3 = r["bones"][n]
			var ahead := -v.z
			if ahead > 0.05 and ahead < 1.0 and absf(v.y) < ahead * CONE_Y and absf(v.x) < ahead * CONE_X:
				seen += 1
	var air := 0
	var air_hips := 99.0
	var ground_hips := -99.0
	for r in rows:
		var hips: float = r["bones"]["Hips"].z
		if r["mode"] == 1:
			air += 1
			air_hips = minf(air_hips, hips)
		else:
			ground_hips = maxf(ground_hips, hips)
	return {"seen": seen, "drift": hi - lo, "frames": rows.size(), "air": air, "trail": air_hips - ground_hips}


func _jump_run(mode: int, pitch: float, walk: float = 0.0) -> Array:
	_walk = walk
	_mode = mode
	_pitch = pitch
	_rows = []
	_me.controller.teleport(Vector3(-12.0, 0.05, -12.0), -90.0, _pitch)
	_cmd = GSFpsCommand.new()
	_cmd.yaw = -90.0
	_cmd.pitch = _pitch
	_cmd.move = Vector2(0.0, _walk)
	await get_tree().create_timer(0.8).timeout
	_record = true
	_cmd = GSFpsCommand.new()
	_cmd.yaw = -90.0
	_cmd.pitch = _pitch
	_cmd.buttons = GSFpsCommand.BUTTON_JUMP
	_cmd.move = Vector2(0.0, _walk)
	await get_tree().create_timer(0.1).timeout
	_cmd = GSFpsCommand.new()
	_cmd.yaw = -90.0
	_cmd.pitch = _pitch
	_cmd.move = Vector2(0.0, _walk)
	await get_tree().create_timer(1.0).timeout
	_record = false
	return _rows


func _run() -> void:
	Engine.physics_ticks_per_second = TICK_RATE
	Engine.max_fps = FPS
	var map: FcMap = FcMap.dm_box()
	_me = FcPlayer.new()
	_me.setup(FcPlayer.Mode.HEADLESS, map, 7, "Mover")
	add_child(_me)
	_me.spawn(Transform3D(Basis(), Vector3(-12.0, 0.05, -12.0)), 0)
	var _c := _me.attach_camera(100.0)
	_me.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(&"nine"))
	await get_tree().physics_frame
	for walk in [0.0, 1.0]:
		for m in [1, 2]:
			var rows: Array = await _jump_run(m, 0.0, walk)
			var w := _measure(rows)
			var what := "mode %d %s" % [m, "walking" if walk > 0.0 else "standing"]
			# The jump clip tucks Foot.L up and the airborne trail carries it behind the eye: before a143455e it peaked at y -0.19, z -0.47 in front of the lens; now it stays well below the eye line (-0.54 measured).
			var best := -9.0
			for r in rows:
				best = maxf(best, r["bones"]["Foot.L"].y)
			_check(best < -0.35, "%s: the tucked Foot.L stays below the eye line" % what, "peak y %.2f m" % best)
			_check(w["frames"] > 30 and w["air"] > 5, "%s: the jump tap was recorded, with frames in the air" % what, "%d frames, %d in the air" % [w["frames"], w["air"]])
			_check(w["seen"] == 0, "%s: no leg bone is on screen at level pitch from takeoff through landing" % what, "%d bone-frames" % w["seen"])
			_check(w["trail"] > 0.5, "%s: the body trails further behind the eye in the air, where the jump clip tucks the knee up to the camera" % what, "%.2f m" % w["trail"])
			_check(w["drift"] < 0.03, "%s: the body keeps its height under the eye through the jump and the landing" % what, "drift %.3f m" % w["drift"])
	await _look_down()
	_report()


## Looking down with only the legs drawn: the cut waist never comes on screen at any pitch, and standing the feet still do.
func _look_down() -> void:
	const RIM := 0.17
	_mode = 1
	for crouched: bool in [false, true]:
		var worst := -9.0
		var worst_at := 0
		var feet := 0
		for pitch in range(20, 90, 3):
			_pitch = -float(pitch)
			_cmd = GSFpsCommand.new()
			_cmd.yaw = -90.0
			_cmd.pitch = _pitch
			_cmd.buttons = GSFpsCommand.BUTTON_CROUCH if crouched else 0
			await get_tree().create_timer(0.5 if pitch == 20 else 0.15).timeout
			var cam := _me.camera
			var low := tan(deg_to_rad(cam.fov * 0.5))
			var sk: Skeleton3D = _me.figure.skeleton()
			var waist: Vector3 = sk.global_transform * GSHumanoidIk.global_pose(sk, sk.find_bone("Abdomen")).origin
			for i in 16:
				var v := cam.global_transform.affine_inverse() * (waist + Vector3(RIM, 0.0, 0.0).rotated(Vector3.UP, TAU * i / 16.0))
				# Above 0 the point is over the bottom edge, in metres at its own depth.
				if v.z < -0.02 and v.y - v.z * low > worst:
					worst = v.y - v.z * low
					worst_at = pitch
			var foot := cam.global_transform.affine_inverse() * (sk.global_transform * GSHumanoidIk.global_pose(sk, sk.find_bone("Foot.R")).origin)
			feet += int(foot.z < -0.02 and foot.y > foot.z * low)
		var what := "crouched" if crouched else "standing"
		_check(worst < 0.0, "looking down %s: the cut waist stays under the bottom of the view" % what, "%.3f m over it at %d down" % [worst, worst_at])
		# Crouched the eye is so low and the folded legs so far under it that keeping the waist out of view keeps the feet out too.
		if crouched:
			print("  note looking down crouched: the feet are in view at %d of 24 pitches" % feet)
		else:
			_check(feet >= 4, "looking down standing: the feet still come into view", "%d of 24 pitches" % feet)

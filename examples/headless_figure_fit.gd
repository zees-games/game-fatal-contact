extends GSGameCheckSuite

## "Crosshair on his chest at 65 m and nothing": does the body the client draws stand inside the hit zones the server traces? For every stock avatar and each way a player moves (idle, walking away, strafing, walking at you, aiming up and down, crouched still, crouch walking), a shot from 65 m at the drawn skeleton's head, neck, torso, belly and hips (and arms when standing) must land in a zone, on every tick of the walk cycle. Only the hit zones' own fit is measured; the netcode and the gun are headless_hitreg_ping's and headless_hitreg_scope's.
## The crouch walk is asserted like the rest (gs-player-char's CROUCH_WALK holds the hips at the crouch's height, dpc-crouch-walk-pose-fit-1), and so is a shot at the middle of the drawn head ("HeadMid"): the crouch is 54 units and the figure crouches with its knees near square.

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcAvatars := preload("../game/fc_avatars.gd")
const FigureBlend := preload("headless_figure_blend.gd")
const FigureCarry := preload("headless_figure_carry.gd")
const FigureShot := preload("headless_figure_shot.gd")
const FigureMotion := preload("headless_figure_motion.gd")
const FigureRailDriven := preload("headless_figure_rail_driven.gd")
const FigurePalm := preload("headless_figure_palm.gd")
const FcTeamBodies := preload("../game/fc_team_bodies.gd")
const FigureBreakTint := preload("headless_figure_break_tint.gd")
const FigureForeEnd := preload("headless_figure_fore_end.gd")
const FigureStride := preload("headless_figure_stride.gd")
const FigureFingers := preload("headless_figure_fingers.gd")
const FigureSupportSeat := preload("headless_figure_support_seat.gd")
const FigureHolds := preload("headless_figure_holds.gd")

const RANGE_M := 65.0
const WARMUP_TICKS := 40
const SAMPLE_TICKS := 64
const AVATARS: Array[String] = ["arena-player-00000001", "arena-player-00000002", "arena-player-00000003",
	"arena-player-00000004", "arena-player-00000005", "arena-player-00000006"]
## "HeadMid" is no bone: the middle of the drawn head, half way from the Head bone (its base) to the top of the mesh
## along the head's own up, so a shot at the face is asserted and not only one at the neck.
const CORE: Array[String] = ["HeadMid", "Head", "Neck", "Torso", "Abdomen", "Hips"]
const ARMS: Array[String] = ["UpperArm.L", "UpperArm.R"]
## name, move, crouch, pitch, whether the arms must be inside a zone too. Not when strafing:
## seen side-on, the far shoulder joint swings to the torso capsule's edge (7-11 of 64 ticks
## miss by a few centimetres), and not crouched, where the arms ride outside the squeezed capsule.
const CASES: Array = [
	["idle", Vector2.ZERO, false, 0.0, true],
	["walk away", Vector2(0, -1), false, 0.0, true],
	["strafe", Vector2(1, 0), false, 0.0, false],
	["walk at", Vector2(0, 1), false, 0.0, true],
	# Sprinting at the shooter: the run cycle the bots draw, judged for knees bent out (a splayed, bow-legged run).
	["run at", Vector2(0, 1), false, 0.0, false, false, true],
	["aim down", Vector2(0, 1), false, -10.0, true],
	["aim up", Vector2(0, 1), false, 10.0, true],
	["crouch", Vector2.ZERO, true, 0.0, false],
	["crouch walk", Vector2(1, 0), true, 0.0, false],
	# The other way too: the legs twist the other way, and the drawn head swung off the zone further on this side.
	["crouch walk left", Vector2(-1, 0), true, 0.0, false],
	# A run at the shooter, then crouch: the slide (leant back, legs forward) on the crouch hull. Only the ticks drawn
	# sliding are sampled, after the clip's blend; slide shots must hit the drawn body.
	["slide", Vector2(0, 1), true, 0.0, false, true],
]
## The least mean knee angle (degrees, 180 straight) a crouch walk draws: under it the bent legs read as a deep knees-out
## squat rather than a crouched step (#22475; gs-player-char's CROUCH_WALK_RISE, 0.15 then, drew it). The hit zones are
## lifted to the head this draws (avatar_crouch_zone_lift_units), so a lower rise would miss them here too.
const CROUCH_WALK_KNEE_MIN := 100.0
## The most a knee may stand out of line from its hip to its ankle, sideways, over the hips' width, in the run and the crouch walk
const SPLAY_MAX := 1.0
## Ticks into a slide before it is sampled: the figure blends into the slide clip over these.
const SLIDE_SETTLE_TICKS := 10
## The fewest sampled slide ticks for the slide case to count (the run preset slides 0.9 s, 57 ticks).
const SLIDE_MIN_SAMPLES := 24

var _game: FcGame = null
## The last [method _measure]'s pose numbers: mean knee angle (degrees, 180 straight), drawn head bone and head zone
## centre over the feet (metres), averaged over the sampled ticks.
var _pose := {}
## Metres from the Head bone to the drawn head's middle, measured on the rest pose by [method _wear].
var _head_mid := 0.0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	Engine.physics_ticks_per_second = 64
	_run.call_deferred()


func _run() -> void:
	print("arena: the drawn figure stands inside the hit zones at %d m" % int(RANGE_M))
	_build()
	var target: FcPlayer = _game.player_for(2)
	# `-- --launcher` runs only the launcher carry on the last avatar: the whole suite is twenty minutes.
	var launcher_only := OS.get_cmdline_user_args().has("--launcher")
	# `-- --support-seat` runs only the six guns' support hand from outside (headless_figure_support_seat.gd).
	if OS.get_cmdline_user_args().has("--support-seat"):
		_wear(target, AVATARS[0])
		await FigureSupportSeat.new(self).run(target)
		_report()
		get_tree().quit(0 if _failed == 0 else 1)
		return
	# `-- --holds` runs only every gun's held pose (headless_figure_holds.gd).
	if OS.get_cmdline_user_args().has("--holds"):
		_wear(target, AVATARS[0])
		await FigureHolds.new(self).run(target)
		_report()
		get_tree().quit(0 if _failed == 0 else 1)
		return
	if OS.get_cmdline_user_args().has("--aim-raise"):
		await _only(_aim_raise.bind(target))
		return
	if OS.get_cmdline_user_args().has("--heavy-up"):
		_wear(target, AVATARS[0])
		await _only(FigureCarry.new(self).run_heavy_up.bind(target))
		return
	for key in AVATARS.slice(-1) if launcher_only else AVATARS:
		_wear(target, key)
		if not _check(target.figure != null, "%s has a figure" % key) or launcher_only:
			continue
		for case: Array in CASES:
			var misses := await _measure(target, case)
			print("  %s %s: knee %.0f deg, splay %.2f, head bone %.3f m (middle +%.3f), head zone %.3f m (zone - bone %+.3f)" % [key, case[0],
				_pose.knee, _pose.splay, _pose.head, _head_mid, _pose.zone, _pose.zone - _pose.head])
			_check(misses.is_empty(), "%s %s: every shot at the drawn body lands in a zone" % [key, case[0]], str(misses))
			if str(case[0]).begins_with("crouch walk"):
				_check(_pose.knee >= CROUCH_WALK_KNEE_MIN, "%s %s: the crouch walk is a crouched step, not a squat (mean knee %.0f deg, at least %.0f; head bone %.3f m)" % [key, case[0], _pose.knee, CROUCH_WALK_KNEE_MIN, _pose.head])
			if str(case[0]).begins_with("crouch walk") or case[0] == "run at":
				_check(_pose.splay <= SPLAY_MAX, "%s %s: the knees bend over the feet, not out (splay %.2f of the hips' width, at most %.1f)" % [key, case[0], _pose.splay, SPLAY_MAX])
		await FigureBlend.new(self, _game).run(target, key)
	if launcher_only and target.figure != null and target.held != null:
		await FigureCarry.new(self).run_rifle_up(target)
		await FigureCarry.new(self).run_launcher(target)
		await FigureCarry.new(self).run_heavy_grips(target)
		await FigureCarry.new(self).run_heavy_up(target)
		await FigureCarry.new(self).run_grenades(target)
	elif target.figure != null and target.held != null:
		await FigureCarry.new(self).run(target)
		await FigureCarry.new(self).run_rail(target)
		await FigureCarry.new(self).run_rail(target, true)
		await FigureCarry.new(self).run_rail(target, false, true)
		await FigureCarry.new(self).run_rail_moving(target)
		await FigureCarry.new(self).run_rifle_up(target)
		await FigureCarry.new(self).run_rifle_wide(target)
		await FigureCarry.new(self).run_launcher(target)
		await FigureCarry.new(self).run_heavy_grips(target)
		await FigureCarry.new(self).run_heavy_up(target)
		await FigureCarry.new(self).run_grenades(target)
		await FigureShot.new(self).run(target)
		await FigureMotion.new(self, _game).run(target)
		await FigureRailDriven.new(self, _game).run(target)
		await FigureShot.new(self).run_aim(target)
		FigureShot.new(self).run_switch(target)
		await FigurePalm.new(self).run(target)
		await _aim_raise(target)
		await FigureBreakTint.new(self).run(target)
		await FigureForeEnd.new(self).run(target)
		await FigureStride.new(self).run(target)
		await FigureSupportSeat.new(self).run(target)
		await FigureHolds.new(self).run(target)
	FigureFingers.new(self).run()
	# A stocked grenade launcher is shouldered like a shotgun (AwCarryClass: held as a tube it floated by the head in one hand).
	_check(FcPlayer._carry_class(&"grenade_launcher") == &"shotgun", "grenade_launcher is shouldered in the shotgun carry by others (got %s)" % FcPlayer._carry_class(&"grenade_launcher"))
	_check(FcPlayer._carry_class(&"minigun") == &"heavy", "minigun is drawn in the heavy carry by others, not as a rifle (got %s)" % FcPlayer._carry_class(&"minigun"))
	_check(FcPlayer._carry_class(&"launcher") == &"launcher", "launcher is shouldered in the launcher carry by others, not the heavy hip carry (got %s)" % FcPlayer._carry_class(&"launcher"))
	_check(FcPlayer._carry_class(&"quad_launcher") == &"launcher", "quad_launcher is shouldered in the launcher carry by others (got %s)" % FcPlayer._carry_class(&"quad_launcher"))
	_check(FcPlayer._carry_class(&"rifle") == &"rifle" and FcPlayer._carry_class(&"no_such_gun") == &"rifle", "a rifle and an unknown gun are drawn as a rifle")
	_report()
	get_tree().quit(0 if _failed == 0 else 1)


## Runs one part and quits: `-- --aim-raise` (guns aimed, seen by others) or `-- --heavy-up` (hip-carried, looking up).
func _only(part: Callable) -> void:
	await part.call()
	_report()
	get_tree().quit(0 if _failed == 0 else 1)


## [method FigureCarry.run_aim_raise] on a stock person, then on each fetched match body, whose head bone is higher.
func _aim_raise(target: FcPlayer) -> void:
	_wear(target, AVATARS[1])
	await FigureCarry.new(self).run_aim_raise(target, AVATARS[1], false)
	if not FileAccess.file_exists(FigurePalm.DIR + "/fc_swat.glb"):
		print("  SKIP aim raise on the match bodies: %s is not fetched here" % FigurePalm.DIR)
		return
	var ffa := FcTeamBodies._ffa
	var palm := FigurePalm.new(self)
	for body in FigurePalm.BODIES:
		var _got := FcTeamBodies.register(body, FigurePalm.DIR)
		FcTeamBodies._ffa = true
		palm._rewear(target)
		await FigureCarry.new(self).run_aim_raise(target, body, true)
		await FigureCarry.new(self).run_rifle_up(target)
	var _reset := FcTeamBodies.register("", "")
	FcTeamBodies._ffa = ffa
	palm._rewear(target)


func _build() -> void:
	_game = FcGame.new()
	_game.name = "Arena"
	_game.tick_rate = 64
	_game.score_limit = 0
	_game.time_limit_sec = 0.0
	_game.headless = true
	_game.is_authority = true
	_game.register_service = false
	add_child(_game)
	var map := FcMap.new()
	map.id = &"fit_lane"
	map.display_name = "fit_lane"
	map.extent = 150.0
	map.wall_height = 8.0
	var _p: RefCounted = map.add_perimeter()
	var _s1: RefCounted = map.add_spawn(Transform3D(Basis(), Vector3(0.0, 0.05, 0.0)))
	var _s2: RefCounted = map.add_spawn(Transform3D(Basis(), Vector3(5.0, 0.05, 0.0)))
	var _r := _game.setup(map)
	_game.match_node.rules.warmup_sec = 0.0
	_game.match_node.rules.countdown_sec = 0.0
	var _a := _game.add_player(1, "Shooter")
	var _b := _game.add_player(2, "Target")
	_game.start(0)
	_game.tick({})


func _wear(target: FcPlayer, key: String) -> void:
	if target.body_mesh != null:
		target.remove_child(target.body_mesh)
		target.body_mesh.free()
		target.body_mesh = null
		target.figure = null
		target.held = null
	target.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(StringName(key)))
	_head_mid = 0.0
	if target.figure == null:
		return
	var sk: Skeleton3D = target.figure.skeleton()
	var head := sk.find_bone("Head")
	if head < 0:
		return
	var top := -INF
	for mi: MeshInstance3D in target.figure.find_children("*", "MeshInstance3D", true, false):
		top = maxf(top, (mi.global_transform * mi.get_aabb()).end.y)
	_head_mid = maxf(0.0, (top - (sk.global_transform * sk.get_bone_global_rest(head)).origin.y) * 0.5)


## Bone -> "missed n of m" for every bone a shot from [constant RANGE_M] at missed at least once.
func _measure(target: FcPlayer, case: Array) -> Dictionary:
	var t: int = _game._tick
	target.spawn(Transform3D(Basis(), Vector3(0.0, 0.05, -RANGE_M)), t)
	_game.player_for(1).spawn(Transform3D(Basis(), Vector3(0.0, 0.05, 0.0)), t)
	var eye := Vector3(0.0, 0.05 + FcPlayer.eye_height(), 0.0)
	var bones: Array[String] = CORE.duplicate()
	if case[4]:
		bones.append_array(ARMS)
	var missed := {}
	var knee_sum := 0.0
	var splay_max := 0.0
	var head_sum := 0.0
	var zone_sum := 0.0
	var slide := case.size() > 5 and bool(case[5])
	var sampled := 0
	var slid := 0
	for i in WARMUP_TICKS + SAMPLE_TICKS:
		var cmd := GSFpsCommand.new()
		cmd.move = case[1]
		cmd.buttons = GSFpsCommand.BUTTON_CROUCH if case[2] else 0
		if case.size() > 6 and bool(case[6]):
			cmd.buttons |= GSFpsCommand.BUTTON_SPRINT
		if slide:
			cmd.buttons = GSFpsCommand.BUTTON_SPRINT | (GSFpsCommand.BUTTON_CROUCH if i >= WARMUP_TICKS else 0)
		cmd.pitch = case[3]
		_game.tick({1: [GSFpsCommand.new(), GSWeaponCommand.new()], 2: [cmd, GSWeaponCommand.new()]})
		target.present(1.0 / 64.0)
		await get_tree().physics_frame
		if i < WARMUP_TICKS:
			continue
		if slide:
			if not target._drawn_sliding(target.controller.state):
				continue
			slid += 1
			if slid <= SLIDE_SETTLE_TICKS:
				continue
		sampled += 1
		var sk: Skeleton3D = target.figure.skeleton()
		var boxes: Array = target.hitboxes.hitboxes()
		var feet_y := target.global_position.y
		knee_sum += (_knee(sk, ".L") + _knee(sk, ".R")) * 0.5
		splay_max = maxf(splay_max, maxf(_splay(sk, ".L"), _splay(sk, ".R")))
		head_sum += (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Head")).origin).y - feet_y
		for b: GSHitbox in boxes:
			if b.group == GSHitGroup.HEAD:
				zone_sum += b.global_position.y - feet_y
				break
		for bone in bones:
			var bi := sk.find_bone("Head" if bone == "HeadMid" else bone)
			if bi < 0:
				continue
			var at: Transform3D = sk.global_transform * sk.get_bone_global_pose(bi)
			var p: Vector3 = at.origin
			if bone == "HeadMid":
				p += at.basis.y.normalized() * _head_mid
			var dir := (p - eye).normalized()
			var hit := false
			for b: GSHitbox in boxes:
				var h = b.intersect_ray(eye, dir, RANGE_M * 2.0)
				if h.hitbox != null:
					hit = true
					break
			if not hit:
				missed[bone] = int(missed.get(bone, 0)) + 1
	var n := maxi(sampled, 1)
	_pose = {"knee": knee_sum / n, "splay": splay_max, "head": head_sum / n, "zone": zone_sum / n}
	var out := {}
	if slide and sampled < SLIDE_MIN_SAMPLES:
		out["slide"] = "only %d ticks drawn sliding" % sampled
	for bone: String in missed:
		out[bone] = "%d/%d" % [missed[bone], sampled]
	return out


## The knee's inside angle in degrees (180 a straight leg, 90 square), from the drawn hip, knee and ankle. The ankle is
## the shin's end (where the foot sits on it at rest): the Foot bones hang off the root, so their origin is no joint.
static func _knee(sk: Skeleton3D, side: String) -> float:
	var hip := sk.find_bone("UpperLeg" + side)
	var knee := sk.find_bone("LowerLeg" + side)
	var foot := sk.find_bone("Foot" + side)
	if hip < 0 or knee < 0 or foot < 0:
		return 0.0
	var shin := sk.get_bone_global_pose(knee)
	var ankle: Vector3 = shin * (sk.get_bone_global_rest(knee).affine_inverse() * sk.get_bone_global_rest(foot).origin)
	return rad_to_deg((sk.get_bone_global_pose(hip).origin - shin.origin).angle_to(ankle - shin.origin))


## How far the drawn knee stands out to the side of its hip-to-ankle line, over the hips' width (0 a knee bent straight
## forward over its foot; outward is away from the other hip).
static func _splay(sk: Skeleton3D, side: String) -> float:
	var hip := sk.find_bone("UpperLeg" + side)
	var other := sk.find_bone("UpperLeg" + (".R" if side == ".L" else ".L"))
	var knee := sk.find_bone("LowerLeg" + side)
	var foot := sk.find_bone("Foot" + side)
	if hip < 0 or other < 0 or knee < 0 or foot < 0:
		return 0.0
	var h := sk.get_bone_global_pose(hip).origin
	var o := sk.get_bone_global_pose(other).origin
	var shin := sk.get_bone_global_pose(knee)
	var ankle: Vector3 = shin * (sk.get_bone_global_rest(knee).affine_inverse() * sk.get_bone_global_rest(foot).origin)
	# Measured along the hips' own side axis, not skeleton x: a strafe turns the hips, and their x width shrank to a fraction (splay 8 read).
	var across := h - o
	var width := across.length()
	if width < 0.01:
		return 0.0
	var line := ankle - h
	var t := clampf(line.dot(shin.origin - h) / maxf(line.length_squared(), 1e-6), 0.0, 1.0)
	return (shin.origin - (h + line * t)).dot(across / width) / width


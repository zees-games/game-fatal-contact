extends RefCounted

## A sidearm carried by others: the pistol and the revolver held at a chest-high ready, never pointed at the floor. The shared
## carry held the grip at the belt and port arms on a sprint, and the muzzle measured 32 degrees down at 0.50 m standing and
## 74 degrees down at the knee sprinting (FC judge, real_match revolver: "points at the floor between the knees").

const FcPlayer := preload("../game/fc_player.gd")
const FigureForeEnd := preload("headless_figure_fore_end.gd")

## The steepest a carried sidearm's muzzle may point down (degrees below level) standing, running and sprinting.
const MAX_DOWN_DEG := 30.0
## The lowest its muzzle may be, against the figure's own bones (metres): carried, this far over the hips; fired, at most this far
## under the shoulder. Fixed heights (0.80 carried, 1.0 firing) asked for the muzzle at or over the stock body's shoulder (0.66 m),
## so the gun covered its face; the old faults (0.14 m sprinting, 0.50 m standing, by the knee and crotch) are still under these.
const MIN_OVER_HIPS_M := 0.10
const MAX_AIM_UNDER_SHOULDER_M := 0.12
## Frames each way of moving is held before it is measured.
const SETTLE := 90
## The farthest the drawn support hand may be from the Rail Rifle's fore-end point (metres): the judge saw it off the gun.
const MAX_SUPPORT_GAP_M := 0.08
## The highest any of the Rail Rifle may stand over the gun shoulder (metres): the judge saw a dark block above it.
const MAX_TOP_OVER_SHOULDER_M := 0.15
## The most the Rail Rifle's muzzle may point down at the ready (degrees): the judge saw it aimed at the floor while running.
const MAX_RAIL_DOWN_DEG := 10.0
## Aimed, the firing hand is at most this far under the head bone, metres, and the muzzle this far off the look, degrees.
const AIM_HAND_UNDER_M := 0.12
const MAX_AIM_OFF_DEG := 25.0
## A rifle fired by others looking up: the most its muzzle may point over and under the look (degrees; it follows the look,
## only the grip is capped, 924a2519) and the most it may stand over the head bone (metres). The judge's defect (fc_military
## D3) was a muzzle 28 degrees over a level look, 0.60 m over the head. run_rifle_up measures over the look; the pistol
## loop's cases measure it above level.
const MAX_RIFLE_UP_DEG := 22.0
const MAX_RIFLE_UNDER_DEG := 8.0
const MAX_RIFLE_OVER_HEAD_M := 0.40
## A rifle runner seen head on ([method run_rifle_wide]): the least the gun elbow may stand out past its shoulder, and the
## least it may travel fore and aft over a stride (metres); under either the runner reads thin and frozen from the waist up.
const MIN_GUN_ELBOW_OUT_M := 0.02
const MIN_ELBOW_SWING_M := 0.16
## A shouldered launcher ([method run_launcher]): the most its muzzle may point down and up (degrees), the most it may turn off
## the look (degrees), how far under the gun shoulder the muzzle may sit (metres) and the most it may turn between two frames.
const MAX_LAUNCHER_DOWN_DEG := 15.0
const MAX_LAUNCHER_UP_DEG := 20.0
const MAX_LAUNCHER_SIDE_DEG := 30.0
const MAX_LAUNCHER_BELOW_SHOULDER_M := 0.20
const MAX_LAUNCHER_STEP_DEG := 6.0
## The nearest a launcher's bore may pass the line from the spine to the head (metres): nearer, its tubes cut the body.
const MIN_LAUNCHER_FROM_SPINE_M := 0.12
const LAUNCHER_REAR_M := 0.8
## The longest the aim held up after a shot may take to be let go (frames).
const RELEASE_FRAMES := 300
## A reload seen by others: how far under the gun shoulder the firing hand may sit (metres; over it, the gun is across the
## face of a big-headed avatar), and how far from it the support hand may be while it is at the magazine or feed (an smg
## magazine well and a shotgun port sit 0.27 m ahead of the grip).
const RELOAD_UNDER_SHOULDER_M := Vector2(0.0, 0.3)
const MAX_RELOAD_HANDS_M := 0.29
## The share of GSHumanoidCarryPose.RELOAD_PATH over which the support hand rests at the magazine well, seating it.
const RELOAD_SEATING := Vector2(0.72, 0.84)
## One gun of each carry class, and the frames a reload is watched for (the support hand's whole trip to the belt and back).
const RELOAD_GUNS: Array[StringName] = [&"pistol", &"revolver", &"smg", &"rifle", &"shotgun", &"sniper", &"minigun", &"launcher",
		&"quad_launcher"]
const RELOAD_FRAMES := 90
## tools/real_match.sh (gs-game's real match capture) films first person, then turns the view behind for 0.2 s and saves it.
const HIDDEN_FRAMES := 6
const SEEN_FRAMES := 12

## Where the firing hand closes on each heavy gun's own model (its grip's middle, model metres), and the farthest the palm may be off
## it: the launcher's hand hung at the chest 10 cm behind the grip.
const HEAVY_GRIPS := {&"launcher": Vector3(0.0, -0.018, -0.16), &"quad_launcher": Vector3(0.0, -0.005, 0.025),
		&"minigun": Vector3(0.0, -0.205, -0.008)}
const MAX_GRIP_GAP_M := 0.05
## How far ahead of the spine the minigun's firing hand is held (metres, at least): the hip carry held it behind the back.
const MIN_MINIGUN_AHEAD_M := 0.05
## How far a held grenade's body may stand off the hand's bones on the palm's side (metres): the palm's own flesh. Nearer, the hand is
## swallowed by it; on the other side it rides on the back of the hand.
const GRENADES: Array[StringName] = [&"frag", &"sticky", &"flash", &"smoke", &"incendiary"]
const GRENADE_OUT_M := Vector2(0.012, 0.028)
const MAX_GRENADE_SIDE_M := 0.03
## The most a held grenade's length may lean from lying across the palm, its top at the thumb (degrees): along the fingers, a can hung off their tips.
const MAX_GRENADE_LEAN_DEG := 15.0
## How far off a held grenade's body the middle of each fingertip may lie (metres), and each tip's length past its last joint: nearer
## than half a finger it comes through the paint, far off the hand is open.
const TIP_CLEAR_M: Dictionary[StringName, Vector2] = {&"Index3.R": Vector2(0.008, 0.04), &"Middle3.R": Vector2(0.008, 0.04), &"Pinky3.R": Vector2(-0.008, 0.04)}
const TIP_M: Dictionary[StringName, float] = {&"Index3.R": 0.05, &"Middle3.R": 0.07, &"Pinky3.R": 0.052}

var suite: GSGameCheckSuite


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run(target: FcPlayer) -> void:
	for id: StringName in [&"pistol", &"revolver"]:
		var art: AwWeaponVisual = AwWeaponArtTable.get_art(id)
		if not suite._check(art != null and FcPlayer._carry_class(id) == &"pistol", "%s is drawn in the sidearm carry by others" % id):
			continue
		var held := target.held as AwWorldModel
		var _e := held.equip(art)
		held.visible = true
		var fig: Node3D = target.figure
		fig.carry.set_class(&"pistol")
		fig.set_hold(FcPlayer.HOLD_GUN)
		# name, speed, sprinting, firing
		for case: Array in [["standing", 0.0, false, false], ["running", 5.0, false, false], ["sprinting", 7.0, true, false], ["firing", 5.0, false, true]]:
			for i in SETTLE:
				fig.set_motion({"sprinting": case[2], "velocity": Vector3(0.0, 0.0, -float(case[1])), "alive": true, "aim": 0.0})
				if case[3] and i % 10 == 0:
					held.on_fired(Vector2(0.9, 0.2), AwWeaponNet.KIND_SHOT, false)
				fig.animate(float(case[1]), 1.0 / 60.0)
				await suite.get_tree().process_frame
			var m: Transform3D = fig.global_transform.affine_inverse() * held.muzzle_transform()
			var down := rad_to_deg(asin(clampf(-(-m.basis.z).normalized().y, -1.0, 1.0)))
			var low := _bone_y(fig, "UpperArm.R") - MAX_AIM_UNDER_SHOULDER_M if case[3] else _bone_y(fig, "Hips") + MIN_OVER_HIPS_M
			suite._check(down < MAX_DOWN_DEG and m.origin.y > low, "%s %s by others: the muzzle %.0f deg down at %.2f m (under %.0f, over %.2f)" % [
				id, case[0], down, m.origin.y, MAX_DOWN_DEG, low])


## The Rail Rifle carried by others (the sniper carry): FC judge, real_match charge_rifle round 8: the run carry pointed straight at the floor, the
## support hand was off the gun, and a dark block stood above the right shoulder.
func run_rail(target: FcPlayer, batched := false, toggled := false) -> void:
	var id := &"charge_rifle"
	var path := ("batched" if batched else "own") + (", seen from behind for 0.2 s" if toggled else "")
	var art: AwWeaponVisual = AwWeaponArtTable.get_art(id)
	if not suite._check(art != null and FcPlayer._carry_class(id) == &"sniper", "%s is drawn in the sniper carry by others" % id):
		return
	var held := target.held as AwWorldModel
	var _e := held.equip(art)
	held.visible = true
	# The fore-end node the hand closes on, as FcPlayer.present tells the figure (_follow_fore_end).
	target._follow_fore_end(false)
	var fig: Node3D = target.figure
	fig.carry.set_class(&"sniper")
	fig.set_hold(FcPlayer.HOLD_GUN)
	var sk: Skeleton3D = fig.skeleton()
	# name, speed, sprinting, crouch, deploying (the swap stance held, as at spawn), shot (a shot then its bolt cycle)
	for case: Array in [["standing", 0.0, false, 0.0, false, false], ["walking", 2.5, false, 0.0, false, false],
			["running", 5.0, false, 0.0, false, false], ["sprinting", 7.0, true, 0.0, false, false],
			["crouched idle", 0.0, false, 1.0, false, false], ["crouch running", 3.0, false, 1.0, false, false],
			["deploying at spawn", 0.0, false, 0.0, true, false], ["walking after a shot", 2.5, false, 0.0, false, true]]:
		var worst_down := -INF
		var worst_gap := 0.0
		var worst_reach := 0.0
		var worst_top := -INF
		fig.carry.switching = case[4]
		for i in SETTLE * 2:
			var phase := i % (HIDDEN_FRAMES + SEEN_FRAMES)
			if toggled:
				var seen := phase >= HIDDEN_FRAMES
				fig.first_person = FcPlayer.OWN_VIEW_THIRD if seen else FcPlayer.OWN_VIEW_BODY
				held.visible = seen
			fig.set_motion({"sprinting": case[2], "velocity": Vector3(0.0, 0.0, -float(case[1])), "alive": true, "aim": 0.0,
					"crouched": float(case[3]) > 0.5, "crouch": float(case[3])})
			if case[5] and i % 40 == 0:
				held.on_fired(Vector2(0.9, 0.2), AwWeaponNet.KIND_SHOT, false)
			# Every frame, as FcPlayer.present does: a re-equip frees the model the node was found on.
			target._follow_fore_end(false)
			if batched:
				FcPlayer.open_figure_batch()
				target._step_figure(float(case[1]), 1.0 / 60.0)
				FcPlayer.close_figure_batch()
			else:
				fig.animate(float(case[1]), 1.0 / 60.0)
			await suite.get_tree().process_frame
			if i < SETTLE or (toggled and phase != HIDDEN_FRAMES + SEEN_FRAMES - 1):
				continue
			var inv: Transform3D = fig.global_transform.affine_inverse()
			var m: Transform3D = inv * held.muzzle_transform()
			var down := rad_to_deg(asin(clampf(-(-m.basis.z).normalized().y, -1.0, 1.0)))
			worst_down = maxf(worst_down, down)
			var hand := FigureForeEnd.support_palm(sk)
			worst_gap = maxf(worst_gap, hand.distance_to(FigureForeEnd._fore_end(held)))
			worst_reach = maxf(worst_reach, held._reachable(held._support_world(), fig).distance_to(held._support_world()))
			var shoulder: Vector3 = inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("UpperArm.R"))).origin
			if i % 15 != 0 and not toggled:
				continue
			for mi: MeshInstance3D in held.find_children("*", "MeshInstance3D", true, false):
				if not mi.is_visible_in_tree() or mi.top_level or mi.mesh == null:
					continue
				var xf: Transform3D = inv * mi.global_transform
				for v: Vector3 in mi.mesh.get_faces():
					worst_top = maxf(worst_top, (xf * v).y - shoulder.y)
		print("  rail %s (%s): muzzle %.0f deg down, support hand %.3f m off the fore-end, gun top %.3f m over the shoulder" % [
			case[0], path, worst_down, worst_gap, worst_top])
		suite._check(worst_down < MAX_RAIL_DOWN_DEG, "%s %s by others (%s): the muzzle at most %.0f deg down (worst %.0f)" % [id, case[0], path, MAX_RAIL_DOWN_DEG, worst_down])
		# Through a swap gs-player-char frees the support hand on purpose (GSHumanoidCarryPose.FREE_FROM: it leaves the
		# foregrip for free_hand); a held two-handed deploy is that addon's to give, so here only the gun's line is judged.
		if not case[4]:
			suite._check(worst_gap < MAX_SUPPORT_GAP_M, "%s %s by others (%s): the support hand on the fore-end (worst %.3f m off, under %.2f; reachable %.3f off)" % [
				id, case[0], path, worst_gap, MAX_SUPPORT_GAP_M, worst_reach])
		suite._check(worst_top < MAX_TOP_OVER_SHOULDER_M, "%s %s by others (%s): nothing of the gun stands above the shoulder (worst %.3f m, under %.2f)" % [
			id, case[0], path, worst_top, MAX_TOP_OVER_SHOULDER_M])
	fig.carry.switching = false
	fig.first_person = FcPlayer.OWN_VIEW_THIRD
	held.visible = true


## The Rail Rifle carried by a body that really moves (FC judge, real_match charge_rifle: "the support hand leaves the rifle when running").
func run_rail_moving(target: FcPlayer) -> void:
	var held := target.held as AwWorldModel
	var _e := held.equip(AwWeaponArtTable.get_art(&"charge_rifle"))
	held.visible = true
	# The fore-end node the hand closes on, as FcPlayer.present tells the figure (_follow_fore_end).
	target._follow_fore_end(false)
	var fig: Node3D = target.figure
	fig.carry.set_class(&"sniper")
	fig.set_hold(FcPlayer.HOLD_GUN)
	var start := target.global_position
	for speed: float in [0.0, 1.1, 5.7]:
		target.global_position = start
		var from := fig.global_position
		var worst := 0.0
		for i in SETTLE * 2:
			target.global_position += Vector3(0.0, 0.0, -speed) / 60.0
			fig.set_motion({"velocity": Vector3(0.0, 0.0, -speed), "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
			target._follow_fore_end(false)
			FcPlayer.open_figure_batch()
			target._step_figure(speed, 1.0 / 60.0)
			FcPlayer.close_figure_batch()
			await suite.get_tree().process_frame
			if i >= SETTLE:
				worst = maxf(worst, _support_gap(fig, held))
		var moved := fig.global_position.distance_to(from)
		print("  rail moving %.1f m/s: the body went %.2f m, support hand %.3f m off the fore-end" % [speed, moved, worst])
		# 180 float32 steps of 9.5 cm drift past is_equal_approx's 1e-5 relative tolerance; a millimetre still proves the body moved.
		suite._check(absf(moved - speed * SETTLE * 2 / 60.0) < 0.001 and worst < MAX_SUPPORT_GAP_M, "charge_rifle carried at %.1f m/s by others: the support hand on the fore-end (worst %.3f m off, under %.2f; body moved %.2f m)" % [
			speed, worst, MAX_SUPPORT_GAP_M, moved])
	target.global_position = start


## Metres from the drawn support palm ([method FigureForeEnd.support_palm], where the arm's solve seats it) to the held gun's
## fore-end node as drawn now (the one [method FcPlayer._follow_fore_end] hands the figure).
static func _support_gap(fig: Node3D, held: AwWorldModel) -> float:
	var hand := FigureForeEnd.support_palm(fig.skeleton())
	return hand.distance_to(FigureForeEnd._fore_end(held))


## A rifle fired by others while looking up (FC judge, real_match fc_military D3: "running with the rifle vertical through the helmet, the left upper
## arm wrenched across the face", bots firing 20-28 degrees up).
func run_rifle_up(target: FcPlayer) -> void:
	var id := &"carbine"
	var held := target.held as AwWorldModel
	var art: AwWeaponVisual = AwWeaponArtTable.get_art(id)
	if not suite._check(art != null and FcPlayer._carry_class(id) == &"rifle", "%s is drawn in the rifle carry by others" % id):
		return
	var _e := held.equip(art)
	held.visible = true
	# The fore-end node the hand closes on, as FcPlayer.present tells the figure (_follow_fore_end).
	target._follow_fore_end(false)
	var fig: Node3D = target.figure
	fig.carry.set_class(&"rifle")
	fig.set_hold(FcPlayer.HOLD_GUN)
	var sk: Skeleton3D = fig.skeleton()
	# name, speed, pitch (degrees, up positive)
	for case: Array in [["standing level", 0.0, 0.0], ["standing 25 up", 0.0, 25.0], ["running 25 up", 5.0, 25.0], ["running 40 up", 5.0, 40.0]]:
		var worst_up := -INF
		var least_up := INF
		var worst_gap := 0.0
		var worst_top := -INF
		var grip_y := 0.0
		for i in SETTLE * 2:
			fig.set_motion({"sprinting": false, "velocity": Vector3(0.0, 0.0, -float(case[1])), "alive": true, "aim": deg_to_rad(float(case[2])),
					"crouched": false, "crouch": 0.0})
			if i % 12 == 0:
				held.on_fired(Vector2(0.9, 0.2), AwWeaponNet.KIND_SHOT, false)
			target._follow_fore_end(false)
			fig.animate(float(case[1]), 1.0 / 60.0)
			await suite.get_tree().process_frame
			if i < SETTLE:
				continue
			var inv: Transform3D = fig.global_transform.affine_inverse()
			var m: Transform3D = inv * held.muzzle_transform()
			var over := rad_to_deg(asin(clampf((-m.basis.z).normalized().y, -1.0, 1.0))) - float(case[2])
			worst_up = maxf(worst_up, over)
			least_up = minf(least_up, over)
			worst_gap = maxf(worst_gap, _support_gap(fig, held))
			var head: Vector3 = inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Head"))).origin
			worst_top = maxf(worst_top, m.origin.y - head.y)
			grip_y = (inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Middle1.R"))).origin).y - head.y
		print("  rifle %s: muzzle %.0f to %.0f deg over the look, support hand %.3f m off the fore-end, muzzle %.3f m over the head bone, grip %.3f" % [
			case[0], least_up, worst_up, worst_gap, worst_top, grip_y])
		suite._check(worst_up < MAX_RIFLE_UP_DEG and least_up > -MAX_RIFLE_UNDER_DEG and worst_top < MAX_RIFLE_OVER_HEAD_M and worst_gap < MAX_SUPPORT_GAP_M,
				"rifle fired by others %s: muzzle %.0f to %.0f deg over the look (%.0f under to %.0f over), %.2f m over the head (under %.2f), support hand %.3f m off (under %.2f)" % [
				case[0], least_up, worst_up, MAX_RIFLE_UNDER_DEG, MAX_RIFLE_UP_DEG, worst_top, MAX_RIFLE_OVER_HEAD_M, worst_gap, MAX_SUPPORT_GAP_M])
	# Level and still again for whatever runs next.
	fig.set_motion({"sprinting": false, "velocity": Vector3.ZERO, "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
	for i in 30:
		fig.animate(0.0, 1.0 / 60.0)
		await suite.get_tree().process_frame


## A gun aimed down its sights comes up to the eye: against the head bone the firing hand is no lower than [constant AIM_HAND_UNDER_M], higher
## than at the ready on a match body, the muzzle along the look and the other hand on the fore-end.
func run_aim_raise(target: FcPlayer, key: String, match_body: bool) -> void:
	var held := target.held as AwWorldModel
	var fig: Node3D = target.figure
	for id: StringName in [&"smg", &"shotgun", &"beamer"] if match_body else [&"smg", &"shotgun"]:
		if not suite._check(held.equip(AwWeaponArtTable.get_art(id)).ok, "%s holds the %s" % [key, id]):
			continue
		held.visible = true
		fig.carry.set_class(FcPlayer._carry_class(id))
		fig.set_hold(FcPlayer.HOLD_GUN)
		var ready := await _aim_at(target, held, false)
		var aimed := await _aim_at(target, held, true)
		var off := absf(rad_to_deg(atan2(aimed.dir.x, -aimed.dir.z)))
		suite._check(aimed.hand >= -AIM_HAND_UNDER_M and (not match_body or aimed.hand > ready.hand + 0.1),
				"%s aims the %s at the eye: hand %.2f m from the head bone (over %.2f), %.2f at the ready" % [key, id, aimed.hand, -AIM_HAND_UNDER_M, ready.hand])
		suite._check(off < MAX_AIM_OFF_DEG and absf(aimed.dir.y) < sin(deg_to_rad(MAX_AIM_OFF_DEG)) and aimed.gap < MAX_SUPPORT_GAP_M,
				"%s aims the %s along the look: %.0f deg aside (under %.0f), %.2f up, support hand %.3f m off" % [key, id, off, MAX_AIM_OFF_DEG, aimed.dir.y, aimed.gap])


## `{hand, dir, gap}` of [param target] settled at the ready or aimed: the firing hand over the head bone, the muzzle's direction, the support gap.
func _aim_at(target: FcPlayer, held: AwWorldModel, aiming: bool) -> Dictionary:
	var fig: Node3D = target.figure
	held.on_aiming(aiming)
	for i in 40:
		fig.set_motion({"sprinting": false, "velocity": Vector3.ZERO, "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
		target._follow_fore_end(false)
		fig.animate(0.0, 1.0 / 60.0)
		await suite.get_tree().process_frame
	held.on_aiming(false)
	var sk: Skeleton3D = fig.skeleton()
	var inv: Transform3D = fig.global_transform.affine_inverse() * sk.global_transform
	var muzzle: Transform3D = fig.global_transform.affine_inverse() * held.muzzle_transform()
	return {"hand": (inv * sk.get_bone_global_pose(sk.find_bone("Middle1.R"))).origin.y - (inv * sk.get_bone_global_pose(sk.find_bone("Head"))).origin.y,
		"dir": -muzzle.basis.z.normalized(), "gap": _support_gap(fig, held)}


## The hip-carried guns of others, level and looking up: a muzzle that follows the look uncapped swings about the shoulder to
## stand over the head.
func run_heavy_up(target: FcPlayer) -> void:
	var held := target.held as AwWorldModel
	var fig: Node3D = target.figure
	var sk: Skeleton3D = fig.skeleton()
	for id: StringName in [&"minigun", &"beamer"]:
		var art: AwWeaponVisual = AwWeaponArtTable.get_art(id)
		if not suite._check(art != null and FcPlayer._carry_class(id) == &"heavy", "%s is drawn in the heavy carry by others" % id):
			continue
		var _e := held.equip(art)
		held.visible = true
		target._follow_fore_end(false)
		fig.carry.set_class(&"heavy")
		fig.set_hold(FcPlayer.HOLD_GUN)
		await _release_aim(target, id)
		# speed, pitch (degrees, up positive), firing
		for case: Array in [[0.0, 0.0, false], [0.0, 45.0, false], [0.0, 80.0, true], [5.0, 45.0, false], [5.0, 80.0, true]]:
			var worst_up := -INF
			var worst_top := -INF
			var worst_grip := -INF
			for i in SETTLE * 2:
				fig.set_motion({"sprinting": false, "velocity": Vector3(0.0, 0.0, -float(case[0])), "alive": true, "aim": deg_to_rad(float(case[1])),
						"crouched": false, "crouch": 0.0})
				if case[2] and i % 6 == 0:
					held.on_fired(Vector2(0.9, 0.2), AwWeaponNet.KIND_SHOT, false)
				target._follow_fore_end(false)
				fig.animate(float(case[0]), 1.0 / 60.0)
				await suite.get_tree().process_frame
				if i < SETTLE:
					continue
				var inv: Transform3D = fig.global_transform.affine_inverse()
				var m: Transform3D = inv * held.muzzle_transform()
				var head: Vector3 = inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Head"))).origin
				var hand: Vector3 = inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Middle1.R"))).origin
				worst_up = maxf(worst_up, rad_to_deg(asin(clampf((-m.basis.z).normalized().y, -1.0, 1.0))))
				worst_top = maxf(worst_top, m.origin.y - head.y)
				worst_grip = maxf(worst_grip, hand.y - head.y)
			var what := "%s fired by others at %.0f m/s looking %.0f up: muzzle %.0f deg up (under %.0f), %.2f m over the head bone (under %.2f), firing hand %.2f m over it" % [
					id, case[0], case[1], worst_up, MAX_RIFLE_UP_DEG, worst_top, MAX_RIFLE_OVER_HEAD_M, worst_grip]
			print("  " + what)
			suite._check(worst_up < MAX_RIFLE_UP_DEG and worst_top < MAX_RIFLE_OVER_HEAD_M, what)
	fig.set_motion({"sprinting": false, "velocity": Vector3.ZERO, "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
	for i in 30:
		fig.animate(0.0, 1.0 / 60.0)
		await suite.get_tree().process_frame


## The rocket launchers carried by others, shouldered, clear of the spine: held at the hip, the quad's tubes ran through the body (FC judge, real_match launcher: D1 one-handed at the right
## thigh with the bell to the floor, D2 held across the waist pointing sideways, D3 the tube turning about 90 degrees between frames).
func run_launcher(target: FcPlayer) -> void:
	var held := target.held as AwWorldModel
	var fig: Node3D = target.figure
	var sk: Skeleton3D = fig.skeleton()
	for id: StringName in [&"launcher", &"quad_launcher"]:
		var art: AwWeaponVisual = AwWeaponArtTable.get_art(id)
		if not suite._check(art != null and FcPlayer._carry_class(id) == &"launcher", "%s is drawn in the launcher carry by others" % id):
			continue
		var _e := held.equip(art)
		held.visible = true
		target._follow_fore_end(false)
		fig.carry.set_class(&"launcher")
		fig.set_hold(FcPlayer.HOLD_GUN)
		await _release_aim(target, id)
		var last_dir := Vector3.ZERO
		# name, speed, sprinting, crouch, reloading, deploying, firing
		for case: Array in [["drawn", 0.0, false, 0.0, false, true, false], ["standing", 0.0, false, 0.0, false, false, false],
				["walking", 2.5, false, 0.0, false, false, false], ["running", 5.0, false, 0.0, false, false, false], ["sprinting", 7.0, true, 0.0, false, false, false],
				["crouch running", 3.0, false, 1.0, false, false, false], ["firing", 2.5, false, 0.0, false, false, true],
				["reloading", 2.5, false, 0.0, true, false, false], ["deploying", 0.0, false, 0.0, false, true, false]]:
			fig.carry.reloading = case[4]
			fig.carry.switching = case[5]
			var worst_down := -INF
			var worst_up := -INF
			var worst_side := 0.0
			var lowest := INF
			var worst_gap := 0.0
			var worst_step := 0.0
			var step_at := ""
			var spine_gap := INF
			for i in SETTLE * 2:
				fig.set_motion({"sprinting": case[2], "velocity": Vector3(0.0, 0.0, -float(case[1])), "alive": true, "aim": 0.0,
						"crouched": float(case[3]) > 0.5, "crouch": float(case[3])})
				if case[6] and i % 40 == 0:
					held.on_fired(Vector2(0.9, 0.2), AwWeaponNet.KIND_SHOT, false)
				target._follow_fore_end(case[4])
				fig.animate(float(case[1]), 1.0 / 60.0)
				await suite.get_tree().process_frame
				var inv: Transform3D = fig.global_transform.affine_inverse()
				var m: Transform3D = inv * held.muzzle_transform()
				var dir := (-m.basis.z).normalized()
				# The step is measured from the stance before too: going into and out of a reload snapped the tube between
				# level and upright from one frame to the next (FC judge, launcher D3, lane B3).
				var turned := 0.0 if last_dir == Vector3.ZERO else rad_to_deg(last_dir.angle_to(dir))
				if turned > worst_step:
					worst_step = turned
					step_at = "frame %d, swap %.2f, weight %.2f, aim %.2f" % [i, fig.carry.swap, fig.carry.weight, fig.carry.aim]
				last_dir = dir
				if i < SETTLE:
					continue
				var pitch := rad_to_deg(asin(clampf(dir.y, -1.0, 1.0)))
				worst_down = maxf(worst_down, -pitch)
				worst_up = maxf(worst_up, pitch)
				worst_side = maxf(worst_side, rad_to_deg(absf(atan2(dir.x, -dir.z))))
				var shoulder: Vector3 = inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("UpperArm.R"))).origin
				lowest = minf(lowest, m.origin.y - shoulder.y)
				var low: Vector3 = inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Abdomen"))).origin
				var high: Vector3 = inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Head"))).origin
				var near := Geometry3D.get_closest_points_between_segments(m.origin, m.origin - dir * LAUNCHER_REAR_M, low, high)
				spine_gap = minf(spine_gap, near[0].distance_to(near[1]))
				if not case[4] and not case[5]:
					worst_gap = maxf(worst_gap, _support_gap(fig, held))
			print("  %s %s: muzzle %.0f down / %.0f up, %.0f deg off the look, %.3f m from shoulder height, support %.3f m off, step %.1f deg, bore %.3f m off the spine" % [
				id, case[0], worst_down, worst_up, worst_side, lowest, worst_gap, worst_step, spine_gap])
			suite._check(spine_gap > MIN_LAUNCHER_FROM_SPINE_M, "%s %s by others: the bore passes %.3f m off the spine (over %.2f)" % [id, case[0], spine_gap, MIN_LAUNCHER_FROM_SPINE_M])
			suite._check(worst_down < MAX_LAUNCHER_DOWN_DEG and worst_up < MAX_LAUNCHER_UP_DEG and worst_side < MAX_LAUNCHER_SIDE_DEG
					and lowest > -MAX_LAUNCHER_BELOW_SHOULDER_M and worst_gap < MAX_SUPPORT_GAP_M and worst_step < MAX_LAUNCHER_STEP_DEG,
					"%s %s by others, shouldered: muzzle %.0f deg down (under %.0f), %.0f up (under %.0f), %.0f off the look (under %.0f), %.2f m from the shoulder (over -%.2f), support %.3f m off (under %.2f), %.1f deg a frame (under %.0f) at %s" % [
					id, case[0], worst_down, MAX_LAUNCHER_DOWN_DEG, worst_up, MAX_LAUNCHER_UP_DEG, worst_side, MAX_LAUNCHER_SIDE_DEG,
					lowest, MAX_LAUNCHER_BELOW_SHOULDER_M, worst_gap, MAX_SUPPORT_GAP_M, worst_step, MAX_LAUNCHER_STEP_DEG, step_at])
	fig.carry.reloading = false
	fig.carry.switching = false
	fig.set_motion({"sprinting": false, "velocity": Vector3.ZERO, "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
	for i in 30:
		fig.animate(0.0, 1.0 / 60.0)
		await suite.get_tree().process_frame


## Every carry class reloading, standing, crouched and walking: the firing hand stays at the chest, under the face.
func run_reload_height(target: FcPlayer) -> void:
	var held := target.held as AwWorldModel
	var fig: Node3D = target.figure
	for id: StringName in RELOAD_GUNS:
		var _e := held.equip(AwWeaponArtTable.get_art(id))
		held.visible = true
		target._follow_fore_end(false)
		fig.carry.set_class(FcPlayer._carry_class(id))
		fig.set_hold(FcPlayer.HOLD_GUN)
		await _release_aim(target, id)
		# name, speed, crouch
		for case: Array in [["standing", 0.0, 0.0], ["crouched", 0.0, 1.0], ["walking", 2.5, 0.0]]:
			var seen := await _reload_under_shoulder(target, float(case[1]), float(case[2]))
			var how := "%s reloading %s by others" % [id, case[0]]
			print("  %s: the firing hand %.2f to %.2f m under the shoulder, the hands %.2f m apart at the magazine" % [how, seen.x, seen.y, seen.z])
			suite._check(seen.x >= RELOAD_UNDER_SHOULDER_M.x and seen.y <= RELOAD_UNDER_SHOULDER_M.y,
				"%s: the gun is at the chest, the firing hand %.2f to %.2f m under the shoulder (%.2f to %.2f)" % [
				how, seen.x, seen.y, RELOAD_UNDER_SHOULDER_M.x, RELOAD_UNDER_SHOULDER_M.y] + _bone_heights(fig))
			suite._check(seen.z < MAX_RELOAD_HANDS_M, "%s: the support hand comes to the magazine, %.2f m from the firing hand (under %.2f)" % [
				how, seen.z, MAX_RELOAD_HANDS_M])
	fig.carry.reloading = false
	fig.set_motion({"sprinting": false, "velocity": Vector3.ZERO, "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})


## Over a reload: the least (x) and most (y) the firing hand sits under its shoulder once the stance is reached, and the
## farthest the support hand is from it while seating the magazine (z, INF if never seen there).
func _reload_under_shoulder(target: FcPlayer, speed: float, crouch: float) -> Vector3:
	var fig: Node3D = target.figure
	var sk: Skeleton3D = fig.skeleton()
	var hand := sk.find_bone("Middle1.R")
	var other := sk.find_bone("Middle1.L")
	var shoulder := sk.find_bone("UpperArm.R")
	var seen := Vector3(INF, -INF, -INF)
	fig.carry.reloading = false
	fig.animate(speed, 1.0 / 60.0)
	fig.carry.reloading = true
	for i in SETTLE + RELOAD_FRAMES:
		fig.set_motion({"sprinting": false, "velocity": Vector3(0.0, 0.0, -speed), "alive": true, "aim": 0.0,
				"crouched": crouch > 0.5, "crouch": crouch})
		target._follow_fore_end(true)
		fig.animate(speed, 1.0 / 60.0)
		await suite.get_tree().process_frame
		var to_fig: Transform3D = fig.global_transform.affine_inverse() * sk.global_transform
		var at: Vector3 = to_fig * sk.get_bone_global_pose(hand).origin
		fig.carry._read_clocks()  # gs-sim owns the carry's clocks; the script's copies are only read back for the script's pose
		var t := float(fig.carry.get(&"_reload_time")) / GSHumanoidCarryPose.RELOAD_PATH
		if t >= RELOAD_SEATING.x and t <= RELOAD_SEATING.y:
			seen.z = maxf(seen.z, at.distance_to(to_fig * sk.get_bone_global_pose(other).origin))
		if i < SETTLE:
			continue
		var d: float = (to_fig * sk.get_bone_global_pose(shoulder).origin).y - at.y
		seen = Vector3(minf(seen.x, d), maxf(seen.y, d), seen.z)
	fig.carry.reloading = false
	return Vector3(seen.x, seen.y, seen.z if seen.z >= 0.0 else INF)


## Head, firing hand, chest and hips over the figure's feet (metres), for a failed reload height's message.
func _bone_y(fig: Node3D, bone: String) -> float:
	var sk: Skeleton3D = fig.skeleton()
	var to_fig: Transform3D = fig.global_transform.affine_inverse() * sk.global_transform
	return (to_fig * sk.get_bone_global_pose(sk.find_bone(bone)).origin).y


func _bone_heights(fig: Node3D) -> String:
	var sk: Skeleton3D = fig.skeleton()
	var to_fig: Transform3D = fig.global_transform.affine_inverse() * sk.global_transform
	var at := PackedStringArray()
	for bone: String in ["Head", "Middle1.R", "UpperArm.R", "Torso", "Hips"]:
		at.append("%s %.2f" % [bone, (to_fig * sk.get_bone_global_pose(sk.find_bone(bone)).origin).y])
	return " [%s]" % ", ".join(at)


## A rifle carried running, seen by whoever it runs at: the gun elbow outside the shoulder and the arms moving with the stride.
func run_rifle_wide(target: FcPlayer) -> void:
	var held := target.held as AwWorldModel
	var _e := held.equip(AwWeaponArtTable.get_art(&"rifle"))
	held.visible = true
	target._follow_fore_end(false)
	var fig: Node3D = target.figure
	fig.carry.set_class(&"rifle")
	fig.set_hold(FcPlayer.HOLD_GUN)
	var sk: Skeleton3D = fig.skeleton()
	# The rifle-up cases before this run at 5 m/s, which latches the sprint clip (its exit sits 0.8 m/s under its entry and a
	# stop does not clear it). Only the walk and run states look at it: a run under the exit lets go, so what is judged is the run
	# a runner from a stand is drawn in.
	for i in 30:
		fig.set_motion({"sprinting": false, "velocity": Vector3(0.0, 0.0, -3.4), "alive": true, "aim": 0.0})
		fig.animate(3.4, 1.0 / 60.0)
		await suite.get_tree().process_frame
	var out := 0.0
	var seen := 0
	var near := INF
	var far := -INF
	for i in SETTLE * 2:
		fig.set_motion({"sprinting": false, "velocity": Vector3(0.0, 0.0, -4.5), "alive": true, "aim": 0.0})
		target._follow_fore_end(false)
		fig.animate(4.5, 1.0 / 60.0)
		await suite.get_tree().process_frame
		if i < SETTLE:
			continue
		var inv: Transform3D = fig.global_transform.affine_inverse() * sk.global_transform
		var elbow: Vector3 = inv * sk.get_bone_global_pose(sk.find_bone("LowerArm.L")).origin
		var shoulder: Vector3 = inv * sk.get_bone_global_pose(sk.find_bone("UpperArm.L")).origin
		out += absf(elbow.x) - absf(shoulder.x)
		seen += 1
		near = minf(near, elbow.z)
		far = maxf(far, elbow.z)
	out /= maxf(seen, 1)
	suite._check(out > MIN_GUN_ELBOW_OUT_M and far - near > MIN_ELBOW_SWING_M,
		"a rifle runner by others: the gun elbow %.3f m outside the shoulder (over %.2f), swinging %.3f m (over %.2f)" % [
		out, MIN_GUN_ELBOW_OUT_M, far - near, MIN_ELBOW_SWING_M])


## Stands still until the aim held up by the last weapon's shots is let go and the gun has stopped turning, so the first stance
## is measured from this weapon's own hold.
func _release_aim(target: FcPlayer, id: StringName) -> void:
	var fig: Node3D = target.figure
	var held := target.held as AwWorldModel
	var last := Vector3.ZERO
	var still := 0
	for i in RELEASE_FRAMES:
		fig.set_motion({"sprinting": false, "velocity": Vector3.ZERO, "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
		target._follow_fore_end(false)
		fig.animate(0.0, 1.0 / 60.0)
		await suite.get_tree().process_frame
		var dir := (-held.muzzle_transform().basis.z).normalized()
		still = still + 1 if fig.carry.aim < 0.01 and rad_to_deg(last.angle_to(dir)) < 0.2 else 0
		last = dir
		if still >= 6:
			break
	suite._check(still >= 6, "%s by others: the last shot's aim is let go before the stances are measured" % id)


## The heavy guns carried by others, standing and sprinting: the firing hand on the grip, and the minigun held in front of the body.
func run_heavy_grips(target: FcPlayer) -> void:
	var held := target.held as AwWorldModel
	var fig: Node3D = target.figure
	var sk: Skeleton3D = fig.skeleton()
	for id: StringName in [&"launcher", &"quad_launcher", &"minigun"]:
		var _e := held.equip(AwWeaponArtTable.get_art(id))
		held.visible = true
		target._follow_fore_end(false)
		fig.carry.set_class(FcPlayer._carry_class(id))
		fig.set_hold(FcPlayer.HOLD_GUN)
		for sprinting: bool in [false, true]:
			for i in SETTLE:
				fig.set_motion({"sprinting": sprinting, "velocity": Vector3(0.0, 0.0, -7.0 if sprinting else 0.0), "alive": true, "aim": 0.0,
						"crouched": false, "crouch": 0.0})
				target._follow_fore_end(false)
				fig.animate(7.0 if sprinting else 0.0, 1.0 / 60.0)
				await suite.get_tree().process_frame
			var palm := _firing_palm(sk)
			var how := "%s %s by others" % [id, "sprinting" if sprinting else "standing"]
			var grip: Vector3 = (held.get(&"_weapon") as Node3D).global_transform * (HEAVY_GRIPS[id] as Vector3)
			suite._check(palm.distance_to(grip) < MAX_GRIP_GAP_M, "%s: the firing palm is %.3f m off the grip (under %.2f)" % [how, palm.distance_to(grip), MAX_GRIP_GAP_M],
					str(sk.global_basis.inverse() * (grip - palm)))
			if id == &"minigun":
				var spine := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Abdomen")).origin
				var ahead := (palm - spine).dot(-fig.global_basis.z.normalized())
				suite._check(ahead > MIN_MINIGUN_AHEAD_M, "%s: the firing hand is %.2f m ahead of the spine (over %.2f)" % [how, ahead, MIN_MINIGUN_AHEAD_M])


## Every grenade carried by others lies in the firing palm; a failure prints how far to move the row's `world_offset`.
func run_grenades(target: FcPlayer) -> void:
	var held := target.held as AwWorldModel
	var fig: Node3D = target.figure
	var sk: Skeleton3D = fig.skeleton()
	target._figure_throws = true
	target._figure_hold_kind = FcPlayer.HOLD_MELEE
	for id in GRENADES:
		target._figure_fist = FcPlayer.grenade_fist(id)
		var art := AwWeaponArtTable.get_art(id)
		var _e := held.equip(art)
		held.visible = true
		fig.set_hold(FcPlayer.HOLD_MELEE)
		for i in SETTLE:
			fig.set_motion({"sprinting": false, "velocity": Vector3.ZERO, "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
			target._step_figure(0.0, 1.0 / 60.0)
			await suite.get_tree().process_frame
		var model := held.get(&"_weapon") as Node3D
		var out := _palm_out(sk)
		var body := AwModelCache.bounds(art.model_path)
		var off := model.global_transform * body.get_center() - _firing_palm(sk)
		var stands := off.dot(out) - _body_radius(body, model)
		var side := (off - out * off.dot(out)).length()
		var hand := (model.get_parent().get_parent() as Node3D).global_basis.inverse()
		var need := "move %.4v, out %.4v" % [hand * (out * (0.019 - stands) - (off - out * off.dot(out))), hand * out]
		suite._check(stands >= GRENADE_OUT_M.x and stands <= GRENADE_OUT_M.y,
				"%s by others: its body stands %.3f m off the hand's bones (%.3f to %.3f)" % [id, stands, GRENADE_OUT_M.x, GRENADE_OUT_M.y], need)
		suite._check(side < MAX_GRENADE_SIDE_M, "%s by others: %.3f m off the palm's middle (under %.2f)" % [id, side, MAX_GRENADE_SIDE_M], need)
		_grenade_across(id, art, model, sk)
		_grenade_wrapped(id, art, model, sk)
	_grenade_thrown(target)
	_gun_first_seen(target)
	await _gun_bashed(target)


## A gun whose model came late is held from the first frame others see it, not raised from hanging arms.
func _gun_first_seen(target: FcPlayer) -> void:
	var _settled := target._figure_hold()
	target.figure.carry.weight = 0.0
	target._figure_hold_wait = true
	var _seen := target._figure_hold()
	suite._check(is_equal_approx(target.figure.carry.weight, 1.0), "a gun drawn late is held the frame it appears", "weight %.2f" % target.figure.carry.weight)


## A gun's bash, as others see it, drives the gun hand out in front and brings it back.
func _gun_bashed(target: FcPlayer) -> void:
	var fig: Node3D = target.figure
	var sk: Skeleton3D = fig.skeleton()
	var was: Array = [target.mirrored, target.mirror_weapon, target.mirror_fire_seq, target.mirror_fire_kind]
	target.mirrored = true
	target.mirror_weapon = &"minigun"
	target.mirror_fire_kind = AwWeaponNet.KIND_SHOT
	var _e := (target.held as AwWorldModel).equip(AwWeaponArtTable.get_art(&"minigun"))
	for i in SETTLE:
		target._animate_figure(target.controller.state, 1.0 / 60.0)
		await suite.get_tree().process_frame
	var ahead := func() -> float: return (_firing_palm(sk) - fig.global_position).dot(-fig.global_basis.z.normalized())
	var before: float = ahead.call()
	target.mirror_fire_kind = AwWeaponNet.KIND_SWING
	target.mirror_fire_seq += 1
	var far := before
	var swung := false
	for i in 40:
		target._animate_figure(target.controller.state, 1.0 / 60.0)
		await suite.get_tree().process_frame
		far = maxf(far, ahead.call())
		swung = swung or (target.held as AwWorldModel)._action_keys == AwWorldModel.SWING_KEYS
	var after: float = ahead.call()
	suite._check(far - before > 0.06 and absf(after - before) < 0.03, "a gun bash by others drives the hand forward and back", "%.2f m out, %.2f m left over" % [far - before, after - before])
	suite._check(not swung, "a bashed gun does not also swing out of the hands", "")
	target.mirrored = was[0]
	target.mirror_weapon = was[1]
	target.mirror_fire_seq = was[2]
	target.mirror_fire_kind = was[3]



## A held grenade lies across the palm as a handle does; a failure prints the row's `world_rotation` and `world_offset`.
func _grenade_across(id: StringName, art: AwWeaponVisual, model: Node3D, sk: Skeleton3D) -> void:
	var out := _palm_out(sk)
	var wrist := sk.find_bone("Middle1.R")
	var along := sk.global_basis * (sk.get_bone_global_pose(sk.get_bone_children(wrist)[0]).origin - sk.get_bone_global_pose(wrist).origin)
	var across := along.cross(out).normalized()  # A right hand's thumb side.
	var lean := rad_to_deg(model.global_basis.y.angle_to(across))
	var hand := (model.get_parent().get_parent() as Node3D).global_transform.affine_inverse()
	var turn := Basis(Quaternion((hand.basis * model.global_basis.y).normalized(), (hand.basis * across).normalized()))
	var middle := hand.basis * (model.global_transform * AwModelCache.bounds(art.model_path).get_center() - (model.get_parent() as Node3D).global_position)
	var seat := hand * (_firing_palm(sk) + out * (_body_radius(AwModelCache.bounds(art.model_path), model) + 0.019)) - turn * middle
	var held := (hand.basis * (model.get_parent() as Node3D).global_basis).orthonormalized()
	var degrees := (Basis.from_euler(art.world_rotation * (PI / 180.0)) * held.inverse() * turn * held).get_euler() * (180.0 / PI)
	suite._check(lean < MAX_GRENADE_LEAN_DEG, "%s by others: leans %.0f deg from across the palm (under %.0f)" % [id, lean, MAX_GRENADE_LEAN_DEG],
			"rotation %.1v offset %.3v" % [degrees, seat])


## The fingers pass round a grenade's body: closed further, their tips came through its paint.
func _grenade_wrapped(id: StringName, art: AwWeaponVisual, model: Node3D, sk: Skeleton3D) -> void:
	var box := AwModelCache.bounds(art.model_path)
	var axis := model.global_basis.y.normalized()
	for finger in TIP_CLEAR_M:
		var bone := sk.global_transform * sk.get_bone_global_pose(sk.find_bone(finger))
		var tip := bone.origin + bone.basis.y.normalized() * TIP_M[finger] - model.global_transform * box.get_center()
		var clear := (tip - axis * tip.dot(axis)).length() - _body_radius(box, model)
		suite._check(clear > TIP_CLEAR_M[finger].x and clear < TIP_CLEAR_M[finger].y,
				"%s by others: the tip of %s is %.3f m off its body (%.3f to %.2f)" % [id, finger, clear, TIP_CLEAR_M[finger].x, TIP_CLEAR_M[finger].y])


static func _body_radius(box: AABB, model: Node3D) -> float:
	return minf(box.size.x, box.size.z) * 0.5 * model.global_basis.x.length()


## Others see the throw: a grenade's use whips the arm over, and the hand is a fist while it holds one.
func _grenade_thrown(target: FcPlayer) -> void:
	var fig: Node3D = target.figure
	var was: Array = [target.mirrored, target.mirror_weapon, target.mirror_fire_seq]
	target.mirrored = true
	target.mirror_weapon = GRENADES[0]
	target._animate_figure(target.controller.state, 1.0 / 60.0)
	suite._check(fig.hold == FcPlayer.HOLD_MELEE, "a held grenade closes the hand round it", str(fig.hold))
	_free_hand_curled(target)
	var idle: bool = fig.arms.release_at >= 1.0
	target.mirror_fire_seq += 1
	target._animate_figure(target.controller.state, 1.0 / 60.0)
	suite._check(idle and fig.arms.release_at < 1.0, "a grenade's use throws the arm over", "release at %.2f" % fig.arms.release_at)
	target.mirrored = was[0]
	target.mirror_weapon = was[1]
	target.mirror_fire_seq = was[2]
	target._animate_figure(target.controller.state, 1.0 / 60.0)


## The hand beside the grenade hangs curled, not flat with its fingers spread.
func _free_hand_curled(target: FcPlayer) -> void:
	var arms: RefCounted = target.figure.arms
	var share: float = arms.free_hand
	var left: Array[float] = []
	for closed: float in [0.0, share]:
		arms.free_hand = closed
		for i in 20:
			target._animate_figure(target.controller.state, 1.0 / 60.0)
		left.append(_open_angle(target.figure))
	arms.free_hand = share
	suite._check(left[0] > 5.0 and left[1] <= left[0] * 0.6, "the hand beside a grenade hangs curled", "%.0f degrees from closed, %.0f without the curl" % [left[1], left[0]])


## The left fingers' mean angle from the closed hand's.
static func _open_angle(fig: Node3D) -> float:
	var sk: Skeleton3D = fig.skeleton()
	var bones: PackedInt32Array = fig.arms._fist_bones
	var sum := 0.0
	var count := 0
	for i in bones.size():
		if sk.get_bone_name(bones[i]).ends_with(".L"):
			sum += rad_to_deg(sk.get_bone_pose_rotation(bones[i]).angle_to(fig.arms._fist_pose[i]))
			count += 1
	return sum / maxi(count, 1)


## The way the firing palm faces: square to the wrist-to-knuckle line, on the side the fingers curl to.
static func _palm_out(sk: Skeleton3D) -> Vector3:
	var wrist := sk.find_bone("Middle1.R")
	var knuckle := sk.get_bone_children(wrist)[0]
	var tip := knuckle
	while not sk.get_bone_children(tip).is_empty():
		tip = sk.get_bone_children(tip)[0]
	var at := sk.get_bone_global_pose(knuckle).origin
	var along := (at - sk.get_bone_global_pose(wrist).origin).normalized()
	var curl := sk.get_bone_global_pose(tip).origin - at
	return (sk.global_basis * (curl - along * curl.dot(along))).normalized()


static func _firing_palm(sk: Skeleton3D) -> Vector3:
	var wrist := sk.find_bone("Middle1.R")
	var knuckle := sk.get_bone_children(wrist)[0]
	return sk.global_transform * sk.get_bone_global_pose(wrist).origin.lerp(sk.get_bone_global_pose(knuckle).origin, FigureForeEnd.PALM_SEAT)

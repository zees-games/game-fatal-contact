extends RefCounted

## The team bodies' support hand on the held gun's live `fore_end` marker: the AK carried, run with and fired. The FC judge
## (fc-avatar-footage-parts-1) saw the left hand off the handguard on both fc_swat and fc_military: the hand went to
## fc-weapons' foregrip point, read off last frame's holder and pulled short by its reach clamp, not to the fore-end the
## gun is drawn with. Measured as the capture draws it: the figure stepped in the batch, then the gun's own frame, then
## the middle of the palm (from the wrist, Middle1.L, toward the knuckle) against the marker's world position, the
## support fingertips not past it along the barrel, and the boots on the drawn shins.
## The same run also reads the hips: the gun run at 5.7 m/s dipped the pelvis to 0.40 of the body's height against the carry's 0.57
## (capture35, fc_swat: a lunge onto every stride), so its least hip height over the carry's must stay above [constant MIN_RUN_HIPS].
## Skipped (no checks) when res://assets/team_bodies is not fetched.

const FcPlayer := preload("../game/fc_player.gd")
const FcAvatars := preload("../game/fc_avatars.gd")
const FcTeamBodies := preload("../game/fc_team_bodies.gd")

const DIR := "res://assets/team_bodies"
const BODIES: Array[String] = ["fc_swat", "fc_military"]
## The farthest the drawn support hand may be from the live fore_end marker (metres).
const MAX_GAP_M := 0.03
## Where on the support hand the marker is measured from: this share of the way from the wrist (Middle1.L, the arm
## IK's end) to the middle knuckle, gs-player-char's PALM_SEAT.
const PALM_SEAT := 0.7
## The farthest a support fingertip may reach ahead of the marker along the barrel (FC judge D2: open fingers past the
## handguard; 0.045 to 0.069 m before the palm was seated).
const MAX_TIPS_AHEAD_M := 0.03
## The farthest a drawn boot (Foot.L/R) may be off its shin's end (FC judge D3: a boot stretched into a flipper, 0.16 to
## 0.23 m): gs-player-char's stretch cap plus a millimetre; a planted boot keeps its own 0.02 to 0.03 m.
const MAX_FEET_GAP_M := GSHumanoidLegs.FOOT_STRETCH + 0.001
## The most a knee may bow outward off its hip-to-ankle line, sideways (metres): judge round 27 D3 saw the military
## run frog-legged, knees far outside the hips over feet held together.
const MAX_KNEE_OUT_M := 0.06
## Frames each way of moving is held before it is measured, then frames measured.
const SETTLE := 90
const MEASURED := 120
## A shot every this many frames while firing (the AK's 600 rpm at 60 fps).
const SHOT_EVERY := 6
## The least the gun run's lowest hips (pelvis over the lowest foot, of head over it) may be of the standing carry's.
const MIN_RUN_HIPS := 0.85

var suite: GSGameCheckSuite


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run(target: FcPlayer) -> void:
	if not FileAccess.file_exists(DIR + "/fc_swat.glb") or not FcTeamBodies.has_bodies():
		print("  SKIP fore-end grip: %s is not fetched here" % DIR)
		return
	var ffa := FcTeamBodies._ffa
	for body in BODIES:
		var got := FcTeamBodies.register(body, DIR)
		FcTeamBodies._ffa = true
		if not suite._check(got.size() == 1 and got[0] == StringName(body), "%s registers" % body, str(got)):
			continue
		_rewear(target)
		var fig: Node3D = target.figure
		var held := target.held as AwWorldModel
		if not suite._check(fig != null and held != null and held.equip(AwWeaponArtTable.get_art(&"rifle")), "%s wears a figure holding the AK" % body):
			continue
		held.visible = true
		fig.carry.set_class(&"rifle")
		fig.set_hold(FcPlayer.HOLD_GUN)
		var sk: Skeleton3D = fig.skeleton()
		var hips := {}
		# name, speed, firing, airborne (a run off a ledge: the judge's frog-legged military frame was in the air), crouched
		# (the bots' crouch walk: the judge's other frog-legged military frame, dm_atrium low, was a deep squat)
		for case: Array in [["rifle carry", 0.0, false, false, false], ["running", 5.74, false, false, false],
				["firing", 0.0, true, false, false], ["running firing", 5.74, true, false, false], ["airborne", 5.74, false, true, false],
				["crouch walk", 1.6, false, false, true]]:
			var worst := 0.0
			var sum := 0.0
			var pelvis := INF
			var ahead := 0.0
			var feet := 0.0
			var splay := 0.0
			for i in SETTLE + MEASURED:
				fig.set_motion({"sprinting": false, "velocity": Vector3(0.0, 0.0, -float(case[1])), "alive": true, "aim": 0.0, "crouched": case[4],
						"crouch": 1.0 if case[4] else 0.0,
						"on_floor": not case[3], "vertical": (4.0 - 8.0 * float(i % 60) / 60.0) if case[3] else 0.0})
				if case[2] and i % SHOT_EVERY == 0:
					held.on_fired(Vector2(0.9, 0.2), AwWeaponNet.KIND_SHOT, false)
				target._follow_fore_end(false)
				FcPlayer.open_figure_batch()
				target._step_figure(float(case[1]), 1.0 / 60.0)
				FcPlayer.close_figure_batch()
				await suite.get_tree().process_frame
				if i < SETTLE:
					continue
				var palm := support_palm(sk)
				var gap := palm.distance_to(_fore_end(held))
				ahead = maxf(ahead, _tips_ahead(sk, held))
				feet = maxf(feet, fig.legs.feet_gap(sk))
				splay = maxf(splay, _knee_out(sk))
				worst = maxf(worst, gap)
				pelvis = minf(pelvis, _hip_share(sk))
				sum += gap
			hips[case[0]] = pelvis
			print("  fore-end %s %s: support palm %.3f m off the live marker (mean %.3f), fingertips %.3f m ahead, feet %.3f m off the shins, knees %.3f m out, hips %.3f"
				% [body, case[0], worst, sum / MEASURED, ahead, feet, splay, pelvis])
			suite._check(splay < MAX_KNEE_OUT_M, "%s %s: the knees over the feet, not bowed outward" % [body, case[0]],
				"%.3f m out of the hip-ankle line (limit %.2f)" % [splay, MAX_KNEE_OUT_M])
			suite._check(ahead < MAX_TIPS_AHEAD_M, "%s %s: the support fingers closed round the fore-end, not reaching past it" % [body, case[0]],
				"tips %.3f m ahead of the marker along the barrel (limit %.2f)" % [ahead, MAX_TIPS_AHEAD_M])
			suite._check(feet < MAX_FEET_GAP_M, "%s %s: the boots on the drawn shins (no stretched foot)" % [body, case[0]],
				"%.3f m off (limit %.3f)" % [feet, MAX_FEET_GAP_M])
			suite._check(worst < MAX_GAP_M, "%s %s: the support hand on the AK's fore_end marker" % [body, case[0]], "worst %.3f m (limit %.2f)" % [worst, MAX_GAP_M])
		var dip: float = float(hips["running"]) / maxf(float(hips["rifle carry"]), 0.001)
		suite._check(dip >= MIN_RUN_HIPS, "%s gun run: the hips are carried, no lunge onto each stride" % body,
			"least %.2f of the carry's hip height (want %.2f)" % [dip, MIN_RUN_HIPS])
	var _reset := FcTeamBodies.register("", "")
	FcTeamBodies._ffa = ffa
	_rewear(target)


## The middle of the drawn support palm ([constant PALM_SEAT] from the wrist, Middle1.L, to its knuckle), world space: the point
## gs-player-char seats on the gun's support point, so every support-hand gap is measured from it, not from the wrist.
static func support_palm(sk: Skeleton3D) -> Vector3:
	var wrist := sk.find_bone("Middle1.L")
	var knuckle := sk.get_bone_children(wrist)[0]
	return (sk.global_transform * sk.get_bone_global_pose(wrist)).origin.lerp(
		(sk.global_transform * sk.get_bone_global_pose(knuckle)).origin, PALM_SEAT)


## The held gun's `fore_end` node as drawn now (its GLB's own or fc-weapons' stand-in), else the point it stands for.
static func _fore_end(held: AwWorldModel) -> Vector3:
	var model := held.get(&"_weapon") as Node3D
	var mark := model.find_child("fore_end", true, false) as Node3D if model != null else null
	return mark.global_position if mark != null else held.fore_end_transform().origin


## The pelvis (the thighs' tops) over the lowest foot, as a share of the head over it: the real-match capture's AVATARLEG hip.
static func _hip_share(sk: Skeleton3D) -> float:
	var y := func(bone: String) -> float: return sk.get_bone_global_pose(sk.find_bone(bone)).origin.y
	var feet := minf(y.call("Foot.L"), y.call("Foot.R"))
	return ((y.call("UpperLeg.L") + y.call("UpperLeg.R")) * 0.5 - feet) / maxf(y.call("Head") - feet, 0.001)


## The farthest either knee bows outward, sideways, off the line from its hip to its ankle (metres, skeleton space).
static func _knee_out(sk: Skeleton3D) -> float:
	var at := func(bone: String) -> Vector3: return sk.get_bone_global_pose(sk.find_bone(bone)).origin
	var most := 0.0
	for side in [".L", ".R"]:
		var other := ".R" if side == ".L" else ".L"
		var hip: Vector3 = at.call("UpperLeg" + side)
		var ankle: Vector3 = at.call("Foot" + side)
		var knee: Vector3 = at.call("LowerLeg" + side)
		var line := ankle - hip
		var t := clampf((knee - hip).dot(line) / maxf(line.length_squared(), 0.000001), 0.0, 1.0)
		var off := knee - (hip + line * t)
		var outward := signf(hip.x - at.call("UpperLeg" + other).x)
		most = maxf(most, off.x * outward)
	return most


func _rewear(target: FcPlayer) -> void:
	if target.body_mesh != null:
		target.remove_child(target.body_mesh)
		target.body_mesh.free()
		target.body_mesh = null
		target.figure = null
		target.held = null
	target.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(FcTeamBodies.look_key(target.player_id)))


## The farthest a support fingertip (index, middle, pinky) reaches ahead of the fore_end marker along the barrel (metres).
## The gun's own -Z is its muzzle.
static func _tips_ahead(sk: Skeleton3D, held: AwWorldModel) -> float:
	var mark := _fore_end(held)
	var model := held.get(&"_weapon") as Node3D
	var forward := -model.global_basis.orthonormalized().z
	var most := -INF
	for f in ["Index1.L", "Middle1.L", "Pinky1.L"]:
		var walk := sk.find_bone(f)
		while not sk.get_bone_children(walk).is_empty():
			walk = sk.get_bone_children(walk)[0]
		most = maxf(most, ((sk.global_transform * sk.get_bone_global_pose(walk)).origin - mark).dot(forward))
	return most

extends RefCounted

## The team bodies' support hand on the held gun's live `fore_end` marker: the AK carried, run with and fired. The FC judge
## (fc-avatar-footage-parts-1) saw the left hand off the handguard on both fc_swat and fc_military: the hand went to
## fc-weapons' foregrip point, read off last frame's holder and pulled short by its reach clamp, not to the fore-end the
## gun is drawn with. Measured as the capture draws it: the figure stepped in the batch, then the gun's own frame, then
## the hand bone (Middle1.L, the arm IK's end) against the marker's world position.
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
		var hand_bone := sk.find_bone("Middle1.L")
		var hips := {}
		# name, speed, firing
		for case: Array in [["rifle carry", 0.0, false], ["running", 5.74, false], ["firing", 0.0, true], ["running firing", 5.74, true]]:
			var worst := 0.0
			var sum := 0.0
			var pelvis := INF
			for i in SETTLE + MEASURED:
				fig.set_motion({"sprinting": false, "velocity": Vector3(0.0, 0.0, -float(case[1])), "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
				if case[2] and i % SHOT_EVERY == 0:
					held.on_fired(Vector2(0.9, 0.2), AwWeaponNet.KIND_SHOT, false)
				target._follow_fore_end(false)
				FcPlayer.open_figure_batch()
				target._step_figure(float(case[1]), 1.0 / 60.0)
				FcPlayer.close_figure_batch()
				await suite.get_tree().process_frame
				if i < SETTLE:
					continue
				var gap := (sk.global_transform * sk.get_bone_global_pose(hand_bone)).origin.distance_to(_fore_end(held))
				worst = maxf(worst, gap)
				pelvis = minf(pelvis, _hip_share(sk))
				sum += gap
			hips[case[0]] = pelvis
			print("  fore-end %s %s: support hand %.3f m off the live marker (mean %.3f), hips %.3f" % [body, case[0], worst, sum / MEASURED, pelvis])
			suite._check(worst < MAX_GAP_M, "%s %s: the support hand on the AK's fore_end marker" % [body, case[0]], "worst %.3f m (limit %.2f)" % [worst, MAX_GAP_M])
		var dip: float = float(hips["running"]) / maxf(float(hips["rifle carry"]), 0.001)
		suite._check(dip >= MIN_RUN_HIPS, "%s gun run: the hips are carried, no lunge onto each stride" % body,
			"least %.2f of the carry's hip height (want %.2f)" % [dip, MIN_RUN_HIPS])
	var _reset := FcTeamBodies.register("", "")
	FcTeamBodies._ffa = ffa
	_rewear(target)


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


func _rewear(target: FcPlayer) -> void:
	if target.body_mesh != null:
		target.remove_child(target.body_mesh)
		target.body_mesh.free()
		target.body_mesh = null
		target.figure = null
		target.held = null
	target.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(FcTeamBodies.look_key(target.player_id)))

extends RefCounted

## A gun fired by others through a running jump. The judge saw the third-person rifle and revolver stand upright for one
## frame on shots (real_match rifle burst f9, revolver f9, f18, f27): it was the front shoe, drawn 0.58 shins off the tucked
## leg as a long dark rod beside the gun (the limb turn limit held the knee back while the foot control followed the clip).
## Followed frame by frame: the muzzle's line, and each shoe on the end of its leg.

const FcPlayer := preload("../game/fc_player.gd")

## The most a carried muzzle may swing between two 60 fps frames around a shot (degrees): the aim comes up over 0.2 s
## and the kick climbs a few degrees, a few degrees a frame; the judge's snap was tens of degrees in one frame.
const MAX_STEP_DEG := 15.0
## The highest a carried muzzle may point (degrees above level) at any frame.
const MAX_UP_DEG := 35.0
## The farthest a drawn shoe may be off the end of its leg, in shins (gs-player-char's own limit).
const MAX_GAP := 0.3
const RUN := 60
const AIR := 40
## Shots in the jump, every this many frames.
const SHOT_EVERY := 9

var suite: GSGameCheckSuite


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run(target: FcPlayer) -> void:
	for id: StringName in [&"rifle", &"revolver", &"pistol", &"grenade_launcher"]:
		var art: AwWeaponVisual = AwWeaponArtTable.get_art(id)
		if not suite._check(art != null, "%s has art to fire by others" % id):
			continue
		var held := target.held as AwWorldModel
		var _e := held.equip(art)
		held.visible = true
		var fig: Node3D = target.figure
		fig.carry.set_class(FcPlayer._carry_class(id))
		fig.set_hold(FcPlayer.HOLD_GUN)
		var sk: Skeleton3D = fig.skeleton()
		var legs: Array = []
		for names: Array in GSHumanoidLegs.LEGS:
			var lower := sk.find_bone(names[1])
			var foot := sk.find_bone(names[2])
			legs.append([lower, foot, sk.get_bone_global_rest(lower).affine_inverse() * sk.get_bone_global_rest(foot).origin])
		var last := Vector3.ZERO
		var step := 0.0
		var up := -90.0
		var gap := 0.0
		for i in RUN + AIR:
			var air := i >= RUN
			fig.set_motion({"on_floor": not air, "alive": true, "vertical": 4.0 if air else 0.0, "velocity": Vector3(0.0, 0.0, -5.0), "aim": 0.0})
			if air and (i - RUN) % SHOT_EVERY == 0:
				held.on_fired(Vector2(0.9, 0.2), AwWeaponNet.KIND_SHOT, false)
			fig.animate(5.0, 1.0 / 60.0)
			await suite.get_tree().process_frame
			var m: Transform3D = fig.global_transform.affine_inverse() * held.muzzle_transform()
			var dir := (-m.basis.z).normalized()
			if i >= RUN - 5:
				step = maxf(step, rad_to_deg(last.angle_to(dir)))
				up = maxf(up, rad_to_deg(asin(clampf(dir.y, -1.0, 1.0))))
			last = dir
			if air:
				sk.force_update_all_bone_transforms()
				for leg: Array in legs:
					var end: Vector3 = leg[2]
					var g := (sk.get_bone_global_pose(leg[1]).origin - sk.get_bone_global_pose(leg[0]) * end).length() / end.length()
					gap = maxf(gap, g)
		suite._check(step < MAX_STEP_DEG and up < MAX_UP_DEG and gap <= MAX_GAP,
				"%s fired by others through a running jump: worst muzzle frame step %.1f deg (under %.0f), highest %.0f deg up (under %.0f), shoe %.2f shins off its leg (at most %.1f)" % [
				id, step, MAX_STEP_DEG, up, MAX_UP_DEG, gap, MAX_GAP])
	# Back on the floor for whatever runs next.
	target.figure.set_motion({"on_floor": true, "alive": true, "velocity": Vector3.ZERO})

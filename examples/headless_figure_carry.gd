extends RefCounted

## A sidearm carried by others: the pistol and the revolver held at a chest-high ready, never pointed at the floor. The shared
## carry held the grip at the belt and port arms on a sprint, and the muzzle measured 32 degrees down at 0.50 m standing and
## 74 degrees down at the knee sprinting (FC judge, real_match revolver: "points at the floor between the knees").

const FcPlayer := preload("../game/fc_player.gd")

## The steepest a carried sidearm's muzzle may point down (degrees below level) standing, running and sprinting.
const MAX_DOWN_DEG := 30.0
## The lowest its muzzle may be over the feet (metres): the old carry's 0.14 m sprint and 0.50 m stand were by the knee and the crotch (the figure is drawn at about 0.83 of the carry's 1.8 m frame).
const MIN_MUZZLE_Y := 0.80
## The lowest it may be held to fire (metres): the old aim fired from the hip, 0.79 m.
const MIN_AIM_Y := 1.0
## Frames each way of moving is held before it is measured.
const SETTLE := 90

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
			var low := MIN_AIM_Y if case[3] else MIN_MUZZLE_Y
			suite._check(down < MAX_DOWN_DEG and m.origin.y > low, "%s %s by others: the muzzle %.0f deg down at %.2f m (under %.0f, over %.2f)" % [
				id, case[0], down, m.origin.y, MAX_DOWN_DEG, low])

extends RefCounted

## The support hand of a stock body on seven guns (shotgun, launcher, revolver, lmg, smg, rifle, machine pistol), seen from
## outside: stood, run with, fired, crouch-walked and reloaded. The judge (rm14, fc-weapons-visual-refill-b) saw the left hand hanging at the chest or
## splayed in front of the magazine on the launcher, lmg, shotgun, rifle and smg, and no reload on any of them.

const FcPlayer := preload("../game/fc_player.gd")
const FigureForeEnd := preload("headless_figure_fore_end.gd")

const WEAPONS: Array[StringName] = [&"shotgun", &"launcher", &"revolver", &"lmg", &"smg", &"rifle", &"machine_pistol"]
## The guns whose reload carries a drawn round to the gun by hand.
const ROUND_WEAPONS: Array[StringName] = [&"launcher", &"quad_launcher", &"grenade_launcher"]
## The farthest the drawn support palm may be from the point fc-weapons sends (metres). The reload's path counts too: a
## hand that stays on the fore-end through a reload is as wrong as one hanging at the hip.
const MAX_GAP_M := 0.05
## The least the support palm must travel, gun-relative, over a reload (metres): fc-weapons' path goes to the well and the belt.
const MIN_RELOAD_TRAVEL_M := 0.12
## The least bend of the support hand's middle finger (degrees from rest) while it holds the gun: closed round it, 78-100
## measured; an open palm is near 0.
const MIN_SUPPORT_CURL_DEG := 60.0
## The least share of the support hand's wrist-to-knuckle line that lies across the bore (0 along it, 1 square across):
## 0.82 to 0.94 measured with the hand turned, 0.36 to 0.45 along the barrel.
const MIN_ACROSS := 0.6
## Past its reach by more than this (metres) the support arm is stretched straight and the hand is not turned across.
const REACH_SLACK_M := 0.01
## Cases printed, not failed, up to their own cap (metres), each with why: owned by another lane, with the gap measured then.
## Over the cap they fail like any case, so a known gap cannot grow unseen.
const KNOWN := {
	"launcher run": [0.075, "the launcher's fore-end node sits 0.15 m past the arm stretched its most, more in the run's swung chest (palm 0.059 m worst, 0.018 mean); the launcher carry is lane B5b's (fc-weapons-visual-refill-b)"],
	"launcher fire": [0.075, "the launcher's fore-end node sits 0.15 m past the arm stretched its most, more in the recoil (palm 0.052 m worst, 0.035 mean); the launcher carry is lane B5b's (fc-weapons-visual-refill-b)"],
}
## A long gun's reload stays at the chest, near level: the most degrees its muzzle may point down, and the farthest its grip may
## sit under the body's own gun shoulder (metres; a height over the feet put it on a big-headed avatar's face). The shared reload drew the smg, rifle and lmg at the hip, muzzle down along
## the thigh, the support hand off it (FC judge, B5a round 3: smg D3/D4, rifle D6, shotgun D4).
const MAX_RELOAD_DROP_DEG := 30.0
const MAX_RELOAD_GRIP_UNDER_M := 0.2
const SETTLE := 60
const MEASURED := 90
const SHOT_EVERY := 6

var suite: GSGameCheckSuite
var _m_worst: float = 0.0
var _m_worst_at: String = ""
var _m_sum: float = 0.0
var _m_n: int = 0
var _m_two: int = 0
var _m_aim_gap: float = 0.0
var _m_mark_gap: float = 0.0
var _m_sw: float = 0.0
var _m_wrist_gap: float = 0.0
var _m_short: float = -9.0
var _m_wrap: float = 0.0
var _m_handed: int = 0
var _m_on_node: int = 0
var _m_travel_lo: Vector3 = Vector3.INF
var _m_travel_hi: Vector3 = -Vector3.INF
var _m_cups: int = 0
var _m_cup_worst: float = 0.0
var _m_drop_worst: float = -90.0
var _m_grip_under: float = -INF


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run(target: FcPlayer) -> void:
	print("arena: the support hand on the gun from outside, seven guns, stood, run, fired, run with and fired, crouched and reloaded")
	var fig: Node3D = target.figure
	var held := target.held as AwWorldModel
	if not suite._check(fig != null and held != null, "a figure holding a gun"):
		return
	var sk: Skeleton3D = fig.skeleton()
	for id in WEAPONS:
		var art := AwWeaponArtTable.get_art(id)
		if art == null:
			print("  SKIP support seat %s: no art row" % id)
			continue
		if not suite._check(held.equip(art).ok, "%s equips" % id):
			continue
		held.visible = true
		fig.carry.set_class(AwWorldModel.carry_class(art))
		fig.set_hold(FcPlayer.HOLD_GUN)
		# name, speed, firing, crouched, reloading
		for case: Array in [["stand", 0.0, false, false, false], ["run", 5.74, false, false, false], ["fire", 0.0, true, false, false], ["run fire", 5.74, true, false, false],
				["crouch walk", 1.6, false, true, false], ["reload", 0.0, false, false, true]]:
			await _measure(target, fig, held, case)
			_judge(fig, held, sk, id, case)
	await _round_in_hand(target, fig, held, sk)


## A launcher's reload seen from outside: the round drawn on its way to the gun is in the support palm on every frame, stood,
## run and with the figure stepped every third frame as a far bot's is (FC judge: "rocket floats with no hand on it").
func _round_in_hand(target: FcPlayer, fig: Node3D, held: AwWorldModel, sk: Skeleton3D) -> void:
	for id in ROUND_WEAPONS:
		var art := AwWeaponArtTable.get_art(id)
		if not suite._check(art != null and held.equip(art).ok, "%s equips" % id):
			continue
		held.visible = true
		fig.carry.set_class(AwWorldModel.carry_class(art))
		fig.set_hold(FcPlayer.HOLD_GUN)
		# name, speed, frames a figure step
		for case: Array in [["stand", 0.0, 1], ["run", 5.74, 1], ["thinned run", 5.74, 3]]:
			var every := int(case[2])
			var worst := 0.0
			var worst_at := ""
			var sum := 0.0
			var drawn := 0
			var curl_least := 180.0
			for i in SETTLE + ceili(float(held._cycle_seconds()) * 60.0) + 10:
				held.on_reloading(i >= SETTLE / 2)
				if i % every == 0:
					fig.set_motion({"sprinting": false, "velocity": Vector3(0.0, 0.0, -float(case[1])), "alive": true, "aim": 0.0,
							"crouched": false, "crouch": 0.0, "on_floor": true, "vertical": 0.0})
					target._follow_fore_end(true)
					FcPlayer.open_figure_batch()
					target._step_figure(float(case[1]), float(every) / 60.0)
					FcPlayer.close_figure_batch()
				await suite.get_tree().process_frame
				var shell := held.get(&"_round") as Node3D
				if i < SETTLE or shell == null or not shell.is_visible_in_tree():
					continue
				# The gun's own holding point: a modelled rocket is not named "rocket" and was measured as a grenade, 0.155 m low.
				var mid := float(held.get(&"_round_held_at"))
				var gap := _off_round(held, shell, mid, FigureForeEnd.support_palm(sk))
				drawn += 1
				sum += gap
				curl_least = minf(curl_least, _bend(sk, "Middle2.L"))
				if gap > worst:
					worst = gap
					worst_at = "share %.2f, carry reload %.2f, handed %s, weight %.2f, sent point %.3f m off the round" % [held._reload_at(),
						float(fig.carry.reload), GSSimFigureSteps.figure_grip(fig)["handed"], float(fig._support_weight), fig.support_point.distance_to(shell.global_transform * Vector3(0.0, mid, 0.0))]
			held.on_reloading(false)
			print("  round in hand %s %s: worst %.3f m, mean %.3f, %d frames, fingers bent %.0f degrees least; %s" % [id, case[0], worst, sum / maxi(drawn, 1), drawn, curl_least, worst_at])
			suite._check(drawn > 20 and worst < MAX_GAP_M, "%s %s reload: the round is in the support hand" % [id, case[0]],
				"worst %.3f m (limit %.3f) over %d frames at %s" % [worst, MAX_GAP_M, drawn, worst_at])


## How far [param palm] is from where a hand holds the round: its middle, [param mid] up the part. A round pushed into a tube
## is let through the hand to its tail, or the hand would follow it in, so there anywhere from the tail to the middle holds it.
func _off_round(held: AwWorldModel, shell: Node3D, mid: float, palm: Vector3) -> float:
	var middle := shell.global_transform * Vector3(0.0, mid, 0.0)
	var share: Vector2 = held.call(&"_round_share", held._reload_at())
	if held.get(&"_round_style") == &"rocket_muzzle" or share.y <= AwWorldModel.ROUND_LINED:
		return palm.distance_to(middle)
	return palm.distance_to(Geometry3D.get_closest_point_to_segment(palm, shell.global_position, middle))


## Steps [param fig] through [param case] (name, speed, firing, crouched, reloading) and gathers the support hand's numbers.
func _measure(target: FcPlayer, fig: Node3D, held: AwWorldModel, case: Array) -> void:
	var sk: Skeleton3D = fig.skeleton()
	_m_worst = 0.0
	_m_worst_at = ""
	_m_sum = 0.0
	_m_n = 0
	_m_two = 0
	_m_aim_gap = 0.0
	_m_mark_gap = 0.0
	_m_sw = 0.0
	_m_wrist_gap = 0.0
	_m_short = -9.0
	_m_wrap = 0.0
	_m_handed = 0
	_m_on_node = 0
	_m_travel_lo = Vector3.INF
	_m_travel_hi = -Vector3.INF
	_m_cups = 0
	_m_cup_worst = 0.0
	_m_drop_worst = -90.0
	_m_grip_under = -INF
	# A reload is watched for one whole cycle of the support hand (a launcher's is three seconds), not a fixed second.
	var reload_frames := maxi(MEASURED, ceili(float(held._cycle_seconds()) * 60.0) + 10) if case[4] else MEASURED
	for i in SETTLE + reload_frames:
		fig.set_motion({"sprinting": false, "velocity": Vector3(0.0, 0.0, -float(case[1])), "alive": true, "aim": 0.0,
				"crouched": case[3], "crouch": 1.0 if case[3] else 0.0, "on_floor": true, "vertical": 0.0})
		if case[2] and i % SHOT_EVERY == 0:
			held.on_fired(Vector2(0.9, 0.2), AwWeaponNet.KIND_SHOT, false)
		if case[4]:
			held.on_reloading(i >= SETTLE / 2 and i < SETTLE / 2 + reload_frames)
		target._follow_fore_end(false)
		FcPlayer.open_figure_batch()
		target._step_figure(float(case[1]), 1.0 / 60.0)
		FcPlayer.close_figure_batch()
		var palm := FigureForeEnd.support_palm(sk)
		var gap := _gap_at_step(fig, held, sk, palm)
		await suite.get_tree().process_frame
		if i < SETTLE:
			continue
		var grip: Dictionary = GSSimFigureSteps.figure_grip(fig)
		var seat: Vector3 = grip["target"]
		if not held._two_art:
			# A sidearm's support hand cups under the gun hand at the carry's own point (gs-player-char CUP_REACH).
			if not fig.support_point.is_finite() and fig.carry.support_grip.is_finite() and fig.carry.style != null \
					and fig.carry.style.support.length() < GSHumanoidFigure.CUP_REACH:
				_m_cups += 1
				_m_cup_worst = maxf(_m_cup_worst, FigureForeEnd.support_palm(sk).distance_to(sk.global_transform * seat))
			continue
		_m_two += 1
		if gap > _m_worst:
			_m_worst_at = "frame %d, on node %s, reload %.2f, swap %.2f, own target %.3f, regrip %.2f, handed %s, wrap %.2f, eased %s, clip %s" % [i, grip["on_node"], float(fig.carry.reload), float(fig.carry.swap), palm.distance_to(sk.global_transform * seat), float(fig._regrip_blend), grip["handed"], float(fig._wrap_w), fig.carry.eased, fig.clip]
		_m_worst = maxf(_m_worst, gap)
		_m_aim_gap = maxf(_m_aim_gap, palm.distance_to(sk.global_transform * seat))
		_m_mark_gap = maxf(_m_mark_gap, palm.distance_to(FigureForeEnd._fore_end(held)))
		_m_sw += float(fig._support_weight)
		_m_wrap += float(fig._wrap_w)
		_m_handed += 1 if grip["handed"] else 0
		_m_on_node += 1 if grip["on_node"] else 0
		var p_s := sk.get_bone_global_pose(sk.find_bone("UpperArm.L")).origin
		var p_e := sk.get_bone_global_pose(sk.find_bone("LowerArm.L")).origin
		var p_w := sk.get_bone_global_pose(sk.find_bone("Middle1.L")).origin
		_m_short = maxf(_m_short, seat.distance_to(p_s) - p_s.distance_to(p_e) - p_e.distance_to(p_w))
		_m_wrist_gap = maxf(_m_wrist_gap, (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Middle1.L"))).origin.distance_to(sk.global_transform * seat))
		_m_sum += gap
		_m_n += 1
		var local := held._holder.global_transform.affine_inverse() * palm
		_m_travel_lo = _m_travel_lo.min(local)
		_m_travel_hi = _m_travel_hi.max(local)
		if case[4] and float(fig.carry.reload) >= 0.99:
			var gun_now := held.get(&"_weapon") as Node3D
			if gun_now != null:
				var to_fig := fig.global_transform.affine_inverse()
				var fwd := (to_fig.basis * -gun_now.global_transform.basis.z).normalized()
				_m_drop_worst = maxf(_m_drop_worst, rad_to_deg(asin(clampf(-fwd.y, -1.0, 1.0))))
				var shoulder := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("UpperArm.R")).origin
				_m_grip_under = maxf(_m_grip_under, (to_fig * shoulder).y - (to_fig * held._holder.global_position).y)


## How far [param palm] is from what the figure was just stepped to hold. Read before the gun's own frame hands over the next
## point: a reload moves that one 5 cm a frame at 60 frames a second and 10 cm on a slow box.
func _gap_at_step(fig: Node3D, held: AwWorldModel, sk: Skeleton3D, palm: Vector3) -> float:
	if not held._two_art:
		return 0.0
	# fc-weapons' reachable fore-end or reload path, as it was handed over.
	var want: Vector3 = fig.support_point if fig.support_point.is_finite() else held._reachable(held._support_world(), fig)
	var gap := palm.distance_to(want)
	# Holding the gun's own drawn fore-end is on the gun too, as the reload eases out on fc-weapons' side.
	var grip: Dictionary = GSSimFigureSteps.figure_grip(fig)
	if grip["on_node"]:
		gap = minf(gap, palm.distance_to(sk.global_transform * (grip["target"] as Vector3)))
	return gap


## Judges what [method _measure] gathered for [param id] doing [param case].
func _judge(fig: Node3D, held: AwWorldModel, sk: Skeleton3D, id: StringName, case: Array) -> void:
	held.on_reloading(false)
	# The support fingers closed round the fore-end, read after the last measured frame: the outside view's open flat
	# palm under the gun (FC judge, B5a round 1: shotgun D1, launcher D2, revolver D3) is a support Middle2.L at rest.
	var curl := _bend(sk, "Middle2.L")
	# The hand across the bore, not along it: the kit has no hand bone, so the fingers ran along the forearm, along the barrel, and curled up out of
	# sight behind the gun; from outside only the flat back of the hand showed (FC judge, B5a round 2, shotgun "open palm under the fore-end").
	var gun := held.get(&"_weapon") as Node3D
	var across := 1.0
	if gun != null:
		var w0 := (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Middle1.L"))).origin
		var k0 := (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Middle2.L"))).origin
		var line := gun.global_transform.basis.orthonormalized().inverse() * (k0 - w0)
		across = absf(line.x) / maxf(line.length(), 1e-6)
	if _m_two == 0 and _m_cups > 0 and not case[4]:
		print("  support seat %s %s: cup grip, palm %.3f m off the carry's cup point worst, %d frames, middle finger bent %.0f degrees" % [id, case[0], _m_cup_worst, _m_cups, curl])
		suite._check(_m_cup_worst < MAX_GAP_M, "%s %s: the support palm cupped under the gun hand" % [id, case[0]],
			"worst %.3f m (limit %.3f)" % [_m_cup_worst, MAX_GAP_M])
		suite._check(curl >= MIN_SUPPORT_CURL_DEG, "%s %s: the support fingers closed round the gun hand, not an open palm" % [id, case[0]],
			"Middle2.L bent %.0f degrees (want %.0f)" % [curl, MIN_SUPPORT_CURL_DEG])
	if _m_two == 0:
		if not case[4]:
			suite._check(_m_cups > 0, "%s %s: the support hand was measured on the gun or cupped under it" % [id, case[0]], "neither in any frame")
		print("  support seat %s %s: one-handed (no support point), cup frames %d" % [id, case[0], _m_cups])
		return
	var travel := (_m_travel_hi - _m_travel_lo).length()
	print("  support seat %s %s: palm %.3f m off the support point worst (mean %.3f), palm travel on the gun %.3f m; off the figure's own target %.3f, off the fore_end marker %.3f, support weight %.2f, wrist off target %.3f, wrap %.2f, handed %d, on node %d of %d, target past the arm by %.3f (skeleton units)"
		% [id, case[0], _m_worst, _m_sum / maxi(_m_n, 1), travel, _m_aim_gap, _m_mark_gap, _m_sw / maxi(_m_n, 1), _m_wrist_gap, _m_wrap / maxi(_m_n, 1), _m_handed, _m_on_node, _m_n, _m_short])
	var known := "%s %s" % [id, case[0]]
	var limit: float = float(KNOWN[known][0]) if KNOWN.has(known) else MAX_GAP_M
	if KNOWN.has(known) and _m_worst >= MAX_GAP_M and _m_worst < limit:
		print("  KNOWN %s: palm %.3f m off (limit %.2f, known cap %.3f): %s" % [known, _m_worst, MAX_GAP_M, limit, KNOWN[known][1]])
	else:
		suite._check(_m_worst < limit, "%s %s: the support palm on the gun, not off it" % [id, case[0]],
			"worst %.3f m (limit %.3f) at %s" % [_m_worst, limit, _m_worst_at])
	if not case[4]:
		suite._check(curl >= MIN_SUPPORT_CURL_DEG, "%s %s: the support fingers closed round the gun, not an open palm" % [id, case[0]],
			"Middle2.L bent %.0f degrees (want %.0f)" % [curl, MIN_SUPPORT_CURL_DEG])
	if not case[4] and _m_short <= REACH_SLACK_M:
		suite._check(across >= MIN_ACROSS, "%s %s: the support hand across the fore-end, not along the barrel" % [id, case[0]],
			"wrist-to-knuckle line %.2f across the bore (want %.2f)" % [across, MIN_ACROSS])
	if case[4] and id != &"launcher" and _m_grip_under > -INF:
		print("  support seat %s reload: muzzle %.0f degrees down worst, grip %.3f m under the shoulder at most" % [id, _m_drop_worst, _m_grip_under])
		suite._check(_m_drop_worst <= MAX_RELOAD_DROP_DEG and _m_grip_under <= MAX_RELOAD_GRIP_UNDER_M, "%s reload: the gun at the chest, near level, not at the hip muzzle down" % id,
			"muzzle %.0f degrees down (most %.0f), grip %.3f m under the shoulder (most %.2f)" % [_m_drop_worst, MAX_RELOAD_DROP_DEG, _m_grip_under, MAX_RELOAD_GRIP_UNDER_M])
	if case[4]:
		suite._check(travel >= MIN_RELOAD_TRAVEL_M, "%s reload: the support hand works the reload, seen from outside" % id,
			"palm travel %.3f m on the gun (want %.2f)" % [travel, MIN_RELOAD_TRAVEL_M])


## How far [param bone] is bent from its rest, in degrees.
static func _bend(sk: Skeleton3D, bone: String) -> float:
	var b := sk.find_bone(bone)
	if b < 0:
		return 0.0
	return rad_to_deg((sk.get_bone_rest(b).basis.get_rotation_quaternion().inverse() * sk.get_bone_pose_rotation(b)).get_angle())


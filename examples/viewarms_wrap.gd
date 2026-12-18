extends RefCounted
## headless_viewarms' firing-hand wrap measure, split out for the file size gate.

const FcViewArms := preload("../game/fc_view_arms.gd")

## The firing hand's wrap ([method check]): tip distance from the handle's line (metres, world), and the
## least cosines of fingers to barrel and palm to the gun's side.
const WRAP_TIP_M := 0.035
const WRAP_ALONG := 0.5
const WRAP_PALM := 0.5


## A sidearm's firing hand wraps its handle: the palm on the handle's right side, the middle and ring tips closed round
## to its left, within WRAP_TIP_M of the handle's line, and the fingers along the barrel, not across it. Reach and pixel
## only hold the wrist on its target; the revolver's gloves met theirs lying flat under the cylinder (FC judge round 11, D1).
static func check(suite: Node, id: StringName) -> void:
	var arms: Node3D = suite._client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var grip: GSViewGrip = arms.get(&"_grip")
	var vm: AwViewModel = suite._client.get("view_model")
	var hands := held.hands()
	if not suite._check(hands.size() == 2 and hands[0].visible, "%s hip: the real firing hand is drawn" % id):
		return
	var hand: GSViewHand = hands[0]
	var weapon: Node3D = vm.get(&"_weapon")
	var b := weapon.global_transform.basis.orthonormalized()
	var at := grip.grip_world()
	var barrel := (vm.muzzle_transform().origin - at)
	barrel = (barrel - b.y * barrel.dot(b.y)).normalized()
	var fingers := hand.global_transform.basis.y.normalized()
	var palm := hand.global_transform.basis.z.normalized()
	var off := 0.0
	var left := INF
	for finger: StringName in [&"middle", &"ring"]:
		var d := hand.global_transform * hand.tip(finger) - at
		off = maxf(off, (d - b.y * d.dot(b.y)).length())
		left = minf(left, -d.dot(b.x))
	var along := fingers.dot(barrel)
	var palm_in := -palm.dot(b.x)
	# The arms' nearest-wrist rule (hand_min_depth) moves a wrist out along the view when its grip is nearer the eye, and
	# the hand then slides off the handle toward the muzzle: the grip itself must sit at least that deep.
	var depth := -(held.global_transform.affine_inverse() * at).z
	var min_depth: float = held.get(&"hand_min_depth")
	suite._check(depth >= min_depth, "%s hip: the firing grip sits %.3f m out, at least the arms' nearest wrist %.2f, so the hand stays on it" % [id, depth, min_depth])
	suite._check(off <= WRAP_TIP_M and left >= 0.0 and along >= WRAP_ALONG and palm_in >= WRAP_PALM,
		"%s hip: the firing fingers close round the handle (tips %.3f m off its line, at most %.3f; %.3f m to its left)" % [id, off, WRAP_TIP_M, left],
		"fingers along the barrel %.2f (at least %.2f), palm toward the gun %.2f (at least %.2f)" % [along, WRAP_ALONG, palm_in, WRAP_PALM])


## The hip phase's checks of one gun.
static func hip_checks(suite: Node, me: Node, id: StringName) -> void:
	suite._check_arms_layer(me, id)
	if id in suite.SIDEARMS:
		suite._check_support_height(id)
		suite._check_hands_on_screen(id)
	# The firing hand closes round the grip on a sidearm and on the long guns too (a flat "paddle", FC judge 2026-12-16).
	if id in suite.SIDEARMS or id in [&"rifle", &"smg", &"lmg"]:
		check(suite, id)
		suite._check_mesh_contact(id)
		suite._check_handle_loop(id)
	if String(AwWeaponArt.row_of(id).get("tier", "")) in ["primary", "heavy"]:
		suite._check_support_contact(id)
	# The shotgun's stock-wrist hand closes round the wrist too: its fingers stood open under the receiver
	# (FC judge, shotgun D1, 2026-12-17). No upright handle, so no handle loop.
	if id == &"shotgun":
		check(suite, id)
		suite._check_mesh_contact(id)
	if id in suite.LAUNCHERS:
		suite._check_gun_on_screen(id)
	if id in suite.SCREEN_RELOADS:
		suite._check_hands_on_screen(id)
	if id in suite.FRONT_GRIP_SIDEARMS:
		var kind: StringName = ((suite._client.get("view_arms") as Node3D).get(&"arms") as GSPlayerViewArms).get(&"_grip").kind
		suite._check(kind == FcViewArms.FOREGRIP_SIDEARM, "%s hip: the support hand holds the front grip in the fore grip's pose (%s, want %s)" % [id, kind, FcViewArms.FOREGRIP_SIDEARM])

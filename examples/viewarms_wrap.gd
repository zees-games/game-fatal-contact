extends RefCounted
## headless_viewarms' firing-hand wrap measure, split out for the file size gate.

const Cuff := preload("viewarms_cuff.gd")
const FcViewArms := preload("../game/fc_view_arms.gd")
const Footage := preload("viewarms_footage.gd")
const ViewarmsScreen := preload("viewarms_screen.gd")
const ViewarmsSeen := preload("viewarms_seen.gd")
const ViewarmsPump := preload("viewarms_pump.gd")
const ViewarmsBurst := preload("viewarms_burst.gd")
const ViewarmsScale := preload("viewarms_scale.gd")
const ViewarmsMag := preload("viewarms_mag.gd")
const ViewarmsStray := preload("viewarms_stray.gd")
const ViewarmsCase := preload("viewarms_case.gd")
const ViewarmsGripWidth := preload("viewarms_grip_width.gd")

## The firing hand's wrap ([method check]): tip distance from the handle's line (metres, world), and the
## least cosines of fingers to barrel and palm to the gun's side.
const WRAP_TIP_M := 0.035
const WRAP_ALONG := 0.5
const WRAP_PALM := 0.5
## A stock-wrist firing hand (FcViewArms kind `sniper`: the marksman and the sniper) points its fingers down and forward
## round the wrist's underside by design (GSViewHandPoses `_sniper_wrist`, fingers (0, -0.9, 0.45)), so it is held to a
## lower along-the-barrel cosine and its tips may close under the wrist's line instead of to its left.
const WRAP_ALONG_WRIST := 0.35
const WRAP_LEFT_WRIST_M := -0.01


## Guns whose firing hand stays on its grip through the whole reload, checked frame by frame (the rifle's opened into
## a claw under the receiver, FC judge rifle D1).
const RELOAD_WRAPS: Array[StringName] = [&"rifle"]


## A sidearm's firing hand wraps its handle: the palm on the handle's right side, the middle and ring tips closed round
## to its left, within WRAP_TIP_M of the handle's line, and the fingers along the barrel, not across it. Reach and pixel
## only hold the wrist on its target; the revolver's gloves met theirs lying flat under the cylinder (FC judge round 11, D1).
static func check(suite: Node, id: StringName) -> void:
	var w := measure(suite)
	if not suite._check(not w.is_empty(), "%s hip: the real firing hand is drawn" % id):
		return
	suite._check(w.depth >= w.min_depth, "%s hip: the firing grip sits %.3f m out, at least the arms' nearest wrist %.2f, so the hand stays on it" % [id, w.depth, w.min_depth])
	var wrist: bool = FcViewArms.hand_kinds.get(id, &"") == &"sniper"
	suite._check(wrapped(w, wrist),
		"%s hip: the firing fingers close round the %s (tips %.3f m off its line, at most %.3f; %.3f m to its left, at least %.2f)" % [id, "stock wrist" if wrist else "handle", w.off, WRAP_TIP_M, w.left, WRAP_LEFT_WRIST_M if wrist else 0.0],
		"fingers along the barrel %.2f (at least %.2f), palm toward the gun %.2f (at least %.2f)" % [w.along, WRAP_ALONG_WRIST if wrist else WRAP_ALONG, w.palm_in, WRAP_PALM])


## One reload frame of the firing hand's wrap into [param wrap]; the first open frame's numbers and phase are kept. The
## magazine's measure (ViewarmsMag) rides along in the same dictionary.
static func reload_frame(suite: Node, wrap: Dictionary, id: StringName) -> void:
	if id in ViewarmsMag.WEAPONS:
		ViewarmsMag.frame(suite, wrap)
	if not id in RELOAD_WRAPS:
		return
	var w := measure(suite)
	if w.is_empty():
		return
	wrap.n += 1
	if wrapped(w) and w.depth >= w.min_depth:
		return
	wrap.open += 1
	if wrap.open == 1:
		var vm: AwViewModel = suite._client.get("view_model")
		var seq: Variant = vm.get(&"_seq") if vm != null else null
		var phase: String = str(seq.phase_at(float(vm.get(&"_reload_fraction")))) if seq != null and vm.get(&"_reload_fraction") != null else "?"
		wrap.line = "first open frame in %s: tips %.3f m off, %.3f m left, along %.2f, palm %.2f, grip depth %.3f (nearest wrist %.2f)" % [phase, w.off, w.left, w.along, w.palm_in, w.depth, w.min_depth]


## The reload's verdicts from what [method reload_frame] kept.
static func reload_checks(suite: Node, id: StringName, wrap: Dictionary) -> void:
	if id in RELOAD_WRAPS:
		suite._check(wrap.n > 0 and wrap.open == 0, "%s reload: the firing fingers stay closed round the handle on every frame (%d of %d frames open)" % [id, wrap.open, wrap.n], wrap.line)
	ViewarmsMag.check(suite, id, wrap)


static func wrapped(w: Dictionary, wrist: bool = false) -> bool:
	return float(w.off) <= WRAP_TIP_M and float(w.left) >= (WRAP_LEFT_WRIST_M if wrist else 0.0) \
		and float(w.along) >= (WRAP_ALONG_WRIST if wrist else WRAP_ALONG) and float(w.palm_in) >= WRAP_PALM


## The firing hand's wrap round its grip now: tips off the handle's line, to its left, fingers along the barrel, palm in,
## and the grip's depth against the arms' nearest wrist; empty when no firing hand is drawn.
static func measure(suite: Node) -> Dictionary:
	var arms: Node3D = suite._client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var grip: GSViewGrip = arms.get(&"_grip")
	var vm: AwViewModel = suite._client.get("view_model")
	var hands := held.hands()
	if hands.size() != 2 or not hands[0].visible:
		return {}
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
	# The arms' nearest-wrist rule (hand_min_depth) moves a wrist out along the view when its grip is nearer the eye, and
	# the hand then slides off the handle toward the muzzle: the grip itself must sit at least that deep.
	var depth := -(held.global_transform.affine_inverse() * at).z
	return {"off": off, "left": left, "along": fingers.dot(barrel), "palm_in": -palm.dot(b.x), "depth": depth, "min_depth": float(held.get(&"hand_min_depth"))}


## The hip phase's checks of one gun.
static func hip_checks(suite: Node, me: Node, id: StringName) -> void:
	suite._check_arms_layer(me, id)
	Cuff.check(suite, id)
	grip_follows_pose(suite, id)
	var hip_seen := ViewarmsScreen.hands(suite._client)
	print("  note  %s hip: hands on the 16:9 frame%s" % [id, hip_seen.line])
	if id in Footage.HIP_CLEAR_OF_HUD:
		# Only hands drawn on the frame: the knife parks its empty hand far off it (x -4, y 10).
		var drawn_most := Vector2(-INF, -INF)
		for box: Rect2 in (hip_seen.boxes as Dictionary).values():
			if box.intersects(Rect2(0.0, 0.0, 1.0, 1.0)):
				drawn_most = drawn_most.max(box.end)
		var slack := float(Footage.HIP_HUD_SLACK.get(id, 0.0))
		suite._check(drawn_most.x <= ViewarmsScreen.HUD_COLUMN_X + slack and drawn_most.y <= ViewarmsScreen.SCREEN_BOTTOM_Y,
			"%s hip: the drawn hands are clear of the HUD column (+%.2f) and the bottom edge" % [id, slack], hip_seen.line)
	if id in suite.SIDEARMS:
		suite._check_support_height(id)
		suite._check_hands_on_screen(id)
	# The firing hand closes round the grip on a sidearm and on the long guns too (a flat "paddle", FC judge). The machine pistol, battle, burst and
	# marksman rifles and the minigun too: their firing hands sat beside or below the grip in footage-1217 (seg3 #28, #34, seg1 #10, seg3 #10); and
	# round the launcher's pistol grip (a flat open glove under it, FC judge, launcher).
	if id == &"knife":
		Footage.check_knife_grip(suite)
		await Footage.check_knife_swing(suite)
	if id in suite.SIDEARMS or id in suite.WRAPPED_LONG or id == &"launcher":
		check(suite, id)
		suite._check_mesh_contact(id)
		suite._check_handle_loop(id)
	if String(AwWeaponArt.row_of(id).get("tier", "")) in ["primary", "heavy"]:
		Footage.check_support_contact(suite, id)
	if float(AwWeaponArt.row_of(id).get("bolt_lift", 0.0)) != 0.0:
		await Footage.check_bolt_hand(suite, me, id)
	if ((suite._client.get("view_arms") as Node3D).get(&"arms") as GSPlayerViewArms).hands().size() == 2 and id not in [&"knife", &"fists"]:
		ViewarmsGripWidth.check(suite, id, suite._weapon_tris(suite._client.get("view_model").get(&"_weapon")))
	ViewarmsSeen.check(suite, id)
	ViewarmsStray.check(suite, id)
	await ViewarmsCase.check(suite, id)
	ViewarmsScale.check(suite, id)
	await ViewarmsPump.check(suite, id)
	await ViewarmsBurst.check(suite, me, id)
	# The pump gun's fingers stood open under the receiver, then on the stock with the pistol grip bare (FC judge, shotgun D1).
	if id == &"shotgun":
		check(suite, id)
		suite._check_mesh_contact(id)
	if id in suite.LAUNCHERS:
		suite._check_gun_on_screen(id)
	if id in suite.SCREEN_RELOADS:
		suite._check_hands_on_screen(id)
	if id in suite.FRONT_GRIP_SIDEARMS:
		var kind: StringName = ((suite._client.get("view_arms") as Node3D).get(&"arms") as GSPlayerViewArms).get(&"_grip").kind
		kind = FcViewArms.GripCurl.bare(kind)
		suite._check(kind == FcViewArms.FOREGRIP_SIDEARM, "%s hip: the support hand holds the front grip in the fore grip's pose (%s, want %s)" % [id, kind, FcViewArms.FOREGRIP_SIDEARM])


## The most the drawn gun may move between two frames across a reload's end, metres.
const RELOAD_END_STEP_M := 0.03


## The drawn gun's position in the camera's frame, or null when there is none.
static func gun_in_view(client: Node, me: Node) -> Variant:
	var model: AwViewModel = me.weapons.view_model()
	var gun: Node3D = model.get(&"_weapon") if model != null else null
	var cam: Camera3D = client.get("player").camera if client != null else null
	if gun == null or cam == null or not gun.is_inside_tree():
		return null
	return cam.global_transform.affine_inverse() * gun.global_position


## The weapon checked before this one, named by a grip miss.
static var previous_id: StringName = &"nothing"


## The grip is the drawn weapon's, not the previous weapon's: one hand for a thrown weapon, a knife or fists, two for a gun,
## whatever was held before it (a rifle's two-hand grip kept on the incendiary read as its 0.6 to 1.0 m look-down miss).
static func grip_follows_pose(suite: Node, id: StringName) -> void:
	var arms: Node3D = suite._client.get("view_arms")
	var grip: GSViewGrip = arms.get(&"_grip")
	var pose: StringName = arms.get(&"_pose")
	var one := pose in FcViewArms.ONE_HAND
	suite._check(grip.is_two_hand() != one, "%s hip: the grip is %s for the %s pose, after %s" % [id, "one hand" if one else "two hands", pose, previous_id], "holds %s" % ["two hands" if grip.is_two_hand() else "one hand"])
	previous_id = id

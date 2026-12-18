extends RefCounted
## headless_viewarms' footage-1217 checks (knife fist and swing, bolt hand, reload turn and magazine, the support hand's mesh
## contact), split out of the suite for the file size gate. Each takes the suite for its client and its helpers.

const ClipRules := preload("../tools/fc_clip_rules.gd")
const ViewarmsScreen := preload("viewarms_screen.gd")

## The knife's fist closes on its handle: palm and the middle and ring tips within this of the knife's mesh, seen from the eye
## at the arms' drawn depth (footage-1217 seg1 #9, seg3 #16: the knife floated with no hand round it).
const KNIFE_GRIP_M := 0.035
## The knife's fist shows on the frame: at least this share of its own height above the frame's bottom edge. In the
## footage-1217 real match it began at 0.96 of the height and ran off it, a glove sliver with the knife floating above.
const KNIFE_FIST_SHOWN := 0.75
## The least the drawn weapon travels over a sprint (camera-local), so a stride shows on every weapon.
const SPRINT_SWING_M := 0.01
## The least angle between the knife's handle (toward its pommel) and the forearm, in space and on the frame. The 1217
## footage measured 8 degrees on the frame (the handle in line with the sleeve). The frame's limit is lower: a blade
## leaning toward the screen centre (the 1218 judge: "held straight up like a candle") points the pommel down
## and to the right, the sleeve's way on the frame, while it still crosses the palm in space.
const KNIFE_OFF_ARM_DEG := 45.0
const KNIFE_OFF_ARM_FRAME_DEG := 25.0
## The least the knife's blade leans from upright toward the screen centre, on the frame.
## How far across the 16:9 frame (0-1) the knife's tip has moved when the capture films a swing: 0.16 read as one pose (1218 D1).
const KNIFE_SWING_FRAME := 0.2
## Seconds past the capture's wait the swing may still be reaching its widest on a loaded host (two slow frames).
const KNIFE_SWING_SLACK := 0.1
const KNIFE_LEAN_DEG := 8.0
## The shipped knife's handle (fc-weapons tools/build_thrown_melee.py): its pommel end, its axis, and the guard
## 0.126 m up it; the index finger closes no further than KNIFE_GUARD_GAP_M below the guard.
const KNIFE_POMMEL := Vector3(0.0, -0.083, 0.052)
const KNIFE_AXIS := Vector3(0.0, 0.8678, -0.4970)
const KNIFE_GUARD_T := 0.126
## Where the ribbed grip starts above the pommel cap (the cap's height).
const KNIFE_GRIP_FROM_T := 0.014
const KNIFE_GUARD_GAP_M := 0.03
## The most ribbed grip left bare below the little finger: the fist spans about 0.045 of the 0.112 grip, so the
## index at the guard leaves about 0.04 below; footage-1217 showed most of the grip and the pommel below the glove.
const KNIFE_POMMEL_BARE_M := 0.045
## The ability prompts (C and Space) on a 1280x720 frame of the 1217 knife real match, 16:9 view units: the blade
## ran up behind them. Grown by 0.01 for the sway a still frame does not draw.
const ABILITY_PROMPTS := Rect2(1003.0 / 1280.0 - 0.01, 318.0 / 720.0 - 0.01, 127.0 / 1280.0 + 0.02, 67.0 / 720.0 + 0.02)
## Guns whose hip hands stay left of the HUD's right column and above the bottom edge (ViewarmsScreen.on_screen).
## footage-1217 real match: the minigun's trigger hand sat under the weapon slots and the ammo panel.
const HIP_CLEAR_OF_HUD: Array[StringName] = [&"minigun", &"knife", &"machine_pistol", &"marksman"]
## How far past the column a gun's hip hand may still reach. The minigun holds its rear housing off the eye, so its muzzle
## cannot rise and its grip cannot move further left without canting the bore past the selftest's heavy slope (38 degrees)
## or drawing it shorter than its 0.23 floor: its trigger hand went from x 0.87-0.96 to 0.83-0.91 (hip_fit_clear 0.12 -> 0.07),
## its centre left of the column. The rest is the straightening on Nightly fc-weapons-visual-refill-b.
const HIP_HUD_SLACK := {&"minigun": 0.05}
## The support hand on a two-handed gun ([method _check_support_contact]): the most its palm's centre may sit off the mesh.
const SUPPORT_CONTACT_M := 0.03
## A cupped support hand: its palm may sit this far off when its middle and index tips are within SUPPORT_TIP_M of the mesh.
const SUPPORT_CUPPED_M := 0.04
## The support palm's least run ahead of the firing grip along the barrel, as a share of its target's run, for a target at
## least SUPPORT_AHEAD_MIN_M ahead ([method check_support_contact]).
const SUPPORT_AHEAD_SHARE := 0.6
const SUPPORT_AHEAD_MIN_M := 0.08
const SUPPORT_TIP_M := 0.005


## How far a reload may swing the muzzle off its hip line, seen from the eye (yaw and pitch together).
const RELOAD_TURN_DEG := 30.0


## Keeps in [param turned] the largest sideways angle (about the eye's up) between the gun's forward this frame and its first
## reload frame's, and the reload phase it happened in.
## How far the gun's own magazine (its middle) may sit from the drawn support palm while the hand carries it (metres).
const MAG_HAND_M := 0.08
## The reload phases in which the hand carries the gun's own magazine; `pouch` only when it was not dropped.
const MAG_CARRIED: Array[String] = ["mag_out", "rise", "show", "mag_in"]


## Keeps in [param mag] the farthest the gun's own magazine, out of its well, sat from the drawn support palm.
static func reload_mag_in_hand(suite: Node, me: Node, id: StringName, mag: Dictionary) -> void:
	if not suite._holding() or me.arsenal.current() == null or me.arsenal.current().def.id != id:
		return
	var model: AwViewModel = me.weapons.view_model()
	var props: Variant = model.get(&"_props") if model != null else null
	var seq: Variant = model.get(&"_seq") if model != null else null
	if not (props is Object) or not (seq is Object):
		return
	var own: Variant = (props as Object).get(&"_own")
	if not (own is Node3D) or not is_instance_valid(own) or not (own as Node3D).is_visible_in_tree():
		return
	var phase := str((seq as Object).call(&"phase_at", float(model.get(&"_reload_fraction"))))
	if not (phase in MAG_CARRIED or (phase == "pouch" and not bool((seq as Object).get(&"dropped")))):
		return
	var arms: Node3D = suite._client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	if held == null or held.hands().size() < 2:
		return
	var cam: Camera3D = suite._client.get("player").camera
	var c: Transform3D = cam.global_transform
	var palm := held.hands()[1].global_transform * Vector3(0.0, 0.05, 0.0)
	var k: float = arms.get(&"_depth")
	palm = c * ((c.affine_inverse() * palm) * k)
	var node := own as Node3D
	var middle := node.global_transform * ((props as Object).get(&"_own_centre") as Vector3)
	var d: float = screen_gap(c, palm, middle, k)
	mag.n += 1
	# FC judge B9 (smg, rifle FP reload): the hand reached the magazine with the fore-end's fingers, a fist closed on air.
	var grip: Variant = arms.get(&"_grip")
	if grip is Object and (grip as Object).get(&"support_kind") != GSViewHandPoses.MAGAZINE:
		mag.open = int(mag.get("open", 0)) + 1
	if d > float(mag.far):
		mag.far = d
		mag.phase = phase


static func reload_turn(suite: Node, me: Node, id: StringName, turned: Dictionary) -> void:
	if not suite._holding() or me.arsenal.current() == null or me.arsenal.current().def.id != id:
		return
	var model: AwViewModel = me.weapons.view_model()
	var gun: Node3D = model.get(&"_weapon") if model != null else null
	if gun == null:
		return
	var art: Variant = model.get(&"_art")
	var forward: Vector3 = (art as Object).get(&"model_forward") if art is Object else Vector3.FORWARD
	var cam: Camera3D = suite._client.get("player").camera
	var along := (cam.global_basis.inverse() * (gun.global_basis * forward)).normalized()
	if turned.rest is float:
		turned.rest = along
		return
	# Sideways only: a magazine gun lifts its muzzle on purpose, a gun swung across the view shows its back.
	var flat := Vector3(along.x, 0.0, along.z)
	var rest_flat := Vector3((turned.rest as Vector3).x, 0.0, (turned.rest as Vector3).z)
	if flat.length() < 0.2 or rest_flat.length() < 0.2:
		return
	var deg := rad_to_deg(flat.angle_to(rest_flat))
	if deg > float(turned.most):
		turned.most = deg
		var seq: Variant = model.get(&"_seq")
		turned.phase = str((seq as Object).call(&"phase_at", float(model.get(&"_reload_fraction")))) if seq is Object else "-"


## How far apart on screen a drawn hand point [param seen] (already pushed out to the gun's depth) and a point on the gun
## [param at] are, in life-size metres at the gun point: the angle between their eye rays times its distance. Depth is left out
## on purpose: GSPlayerViewArms keeps a wrist [member FcViewArms.hand_min_depth] off the eye, so a hand on a knob or magazine
## nearer than that is drawn further along the same ray, the same pixels a little larger.
static func screen_gap(c: Transform3D, seen: Vector3, at: Vector3, k: float) -> float:
	var p := c.affine_inverse() * seen
	var t := c.affine_inverse() * at
	return p.normalized().angle_to(t.normalized()) * t.length() / k


## How near the drawn firing palm stays to a turn-bolt's knob while the hand is on it, and how far the gun may swing off its
## hip line through the cycle. footage-1217 seg1 #10, #12, seg3 #29: on the marksman the right hand stayed a fist beside the
## grip, the bolt floated off the rifle and the rifle swung near-vertical between shots.
const BOLT_HAND_M := 0.08
const BOLT_SWING_DEG := 30.0

## Fires one shot from the hip and follows the cycle frame by frame: the firing hand (seen where the eye sees it, as
## [method _check_mesh_contact] does) must reach the handle's knob while [method AwViewModel.bolt_grip_amount] says it is
## on it, and the muzzle must stay within [constant BOLT_SWING_DEG] of where it pointed before the shot.
static func check_bolt_hand(suite: Node, me: Node, id: StringName) -> void:
	var arms: Node3D = suite._client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var vm: AwViewModel = suite._client.get("view_model")
	var art: AwWeaponVisual = vm.get(&"_art")
	var holder: Node3D = vm.get(&"_holder")
	var cam: Camera3D = suite._client.get("player").camera
	var k: float = arms.get(&"_depth")
	var along := func() -> Vector3:
		var gun: Node3D = vm.get(&"_weapon")
		return (cam.global_basis.inverse() * (gun.global_basis * art.model_forward)).normalized()
	var rest: Vector3 = along.call()
	me.arsenal.current().magazine = maxi(me.arsenal.current().magazine, 3)
	Input.action_press(&"arena_fire")
	await suite.get_tree().process_frame
	Input.action_release(&"arena_fire")
	var on := 0
	var far := 0.0
	var worst := ""
	var swing := 0.0
	var end := Time.get_ticks_msec() + int((art.cycle_time + 0.6) * 1000.0)
	while Time.get_ticks_msec() < end:
		await suite.get_tree().process_frame
		swing = maxf(swing, rad_to_deg((along.call() as Vector3).angle_to(rest)))
		if vm.bolt_grip_amount() < 0.9 or held.hands().is_empty():
			continue
		var c: Transform3D = cam.global_transform
		var palm := held.hands()[0].global_transform * Vector3(0.0, 0.05, 0.0)
		palm = c * ((c.affine_inverse() * palm) * k)
		var shift: Vector3 = vm.get(&"_cycle_shift")
		var knob := holder.get_parent_node_3d().global_transform * (holder.transform * art.cycle_at + shift)
		var gap := screen_gap(c, palm, knob, k)
		if gap > far:
			far = gap
			worst = "palm %s knob %s in the eye's space" % [c.affine_inverse() * palm, c.affine_inverse() * knob]
		on += 1
	suite._check(on > 0 and far <= BOLT_HAND_M, "%s bolt: the firing hand is on the handle's knob while it works it (%.3f m at worst, at most %.2f; %d frames on it)" % [id, far, BOLT_HAND_M, on], "depth x%.2f, %s" % [k, worst])
	suite._check(swing <= BOLT_SWING_DEG, "%s bolt: the gun swings at most %.0f degrees off its hip line through the cycle (%.0f)" % [id, BOLT_SWING_DEG, swing])
	await suite._seconds(0.3)


## The knife is in the fist, not beside it: palm and the middle and ring tips within KNIFE_GRIP_M of the knife's own mesh.
## Degrees a swing's keys [param keys] ([t, offset, rot]) are turned at fraction [param t], linear between keys.
static func key_turn(keys: Array, t: float) -> float:
	for i in range(1, keys.size()):
		var b: Array = keys[i]
		if t <= float(b[0]):
			var a: Array = keys[i - 1]
			var f := inverse_lerp(float(a[0]), float(b[0]), t)
			return (a[2] as Vector3).lerp(b[2] as Vector3, f).length()
	return 0.0


static func check_knife_grip(suite: Node) -> void:
	var arms: Node3D = suite._client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var weapon: Node3D = (suite._client.get("view_model") as AwViewModel).get(&"_weapon")
	var tris: PackedVector3Array = suite._weapon_tris(weapon) if weapon != null else PackedVector3Array()
	if not suite._check(not tris.is_empty(), "knife hip: the knife is drawn with a mesh"):
		return
	# The real-match capture films a semi gun's press 0.04 s on, a swing after the melee wait: on the gun's wait the knife
	# never showed a slash in 30 frames (1218 judge D4).
	var catalogue: Object = suite._client.get("player").arsenal.catalogue
	var knife_early := ClipRules.one_per_press(catalogue.get_def(&"knife"))
	var pistol_early := ClipRules.one_per_press(catalogue.get_def(&"pistol"))
	suite._check(not knife_early and pistol_early, "knife hip: the capture films the knife's swing on the melee wait, a pistol's press on the gun's (knife early %s, pistol early %s)" % [knife_early, pistol_early])
	# And the melee wait lands in the swing, not before it: at 0.12 s the blade had barely left the hold and 30 frames
	# showed no slash on any camera (1218 judge D1). Both the view swing and the person's (world model) are well turned.
	var wait := ClipRules.swing_peak_wait()
	var world_turn := key_turn(AwWorldModel.SWING_KEYS, wait / AwWorldModel.SWING_SECONDS)
	var tun := AwWeaponPoseTunables.new()
	var view_turn := key_turn(tun.swing_keys, wait / tun.swing_seconds)
	suite._check(wait >= 0.15 and wait <= 0.3 and view_turn >= 30.0 and world_turn >= 30.0, "knife hip: the capture films the swing at its peak (wait %.3f s, view turned %.0f deg, person's arm %.0f deg; 0.15-0.3 s, both at least 30)" % [wait, view_turn, world_turn])
	var hand: GSViewHand = held.hands()[0]
	var k: float = arms.get(&"_depth")
	var cam := (suite._client.get("player").camera as Camera3D).global_transform
	var worst := 0.0
	var line := "depth x%.2f" % k
	for key: StringName in [&"palm", &"middle", &"ring"]:
		var local := Vector3(0.0, 0.05, 0.0) if key == &"palm" else hand.tip(key)
		var p := cam * ((cam.affine_inverse() * (hand.global_transform * local)) * k)
		var d: float = suite._closest_on(tris, p).distance_to(p) / k
		line += " %s %.3f" % [key, d]
		worst = maxf(worst, d)
	suite._check(worst <= KNIFE_GRIP_M, "knife hip: the fist closes on the knife's handle (worst %.3f m off its mesh, at most %.3f)" % [worst, KNIFE_GRIP_M], line)
	# Up against the guard, not at the pommel: the 1217 judge saw the ribbed grip bare between the guard and the
	# fingers. The index finger's place along the handle, from the guard, in the model's own metres.
	var index_w := cam * ((cam.affine_inverse() * (hand.global_transform * hand.tip(&"index"))) * k)
	var t := (weapon.global_transform.affine_inverse() * index_w - KNIFE_POMMEL).dot(KNIFE_AXIS)
	suite._check(KNIFE_GUARD_T - t <= KNIFE_GUARD_GAP_M, "knife hip: the index finger rides up against the guard (%.3f m below it along the handle, at most %.3f)" % [KNIFE_GUARD_T - t, KNIFE_GUARD_GAP_M], "index t %.3f of guard %.3f" % [t, KNIFE_GUARD_T])
	# Nor the pommel half bare below the little finger (1217 real match: the ribbed handle ran on past the fist "through the wrist").
	var pinky_w := cam * ((cam.affine_inverse() * (hand.global_transform * hand.tip(&"pinky"))) * k)
	var tp := (weapon.global_transform.affine_inverse() * pinky_w - KNIFE_POMMEL).dot(KNIFE_AXIS)
	suite._check(tp - KNIFE_GRIP_FROM_T <= KNIFE_POMMEL_BARE_M, "knife hip: the little finger closes near the handle's end (%.3f m of bare handle below it, at most %.3f)" % [tp - KNIFE_GRIP_FROM_T, KNIFE_POMMEL_BARE_M], "pinky t %.3f, index t %.3f, handle %.3f-%.3f" % [tp, t, KNIFE_GRIP_FROM_T, KNIFE_GUARD_T])
	# Across the palm, out of the little-finger side: the 1217 real match drew the pommel running on down the forearm
	# (the handle in line with the sleeve, "through the wrist"). The hand's -Y is the forearm (GSViewHand's frame).
	var to_pommel := -(weapon.global_transform.basis * KNIFE_AXIS).normalized()
	var forearm := -hand.global_transform.basis.y.normalized()
	# The drawn forearm where the skeleton has one: wrist to elbow, as bent, not the hand's own frame.
	var skels := held.find_children("*", "Skeleton3D", true, false)
	if not skels.is_empty():
		var skel := skels[0] as Skeleton3D
		var lower := skel.find_bone("LowerArm.R")
		if lower >= 0:
			var elbow_w := skel.global_transform * skel.get_bone_global_pose(lower).origin
			forearm = (elbow_w - hand.global_position).normalized()
	var off_arm := rad_to_deg(to_pommel.angle_to(forearm))
	var cam3d := suite._client.get("player").camera as Camera3D
	var grip_px := cam3d.unproject_position(index_w)
	var pommel_px := cam3d.unproject_position(cam * ((cam.affine_inverse() * (weapon.global_transform * KNIFE_POMMEL)) * k))
	var wrist_px := cam3d.unproject_position(cam * ((cam.affine_inverse() * hand.global_position) * k))
	var elbow_px := cam3d.unproject_position(cam * ((cam.affine_inverse() * (hand.global_position + forearm * 0.25)) * k))
	var on_screen := rad_to_deg((pommel_px - grip_px).angle_to(elbow_px - wrist_px))
	suite._check(off_arm >= KNIFE_OFF_ARM_DEG and absf(on_screen) >= KNIFE_OFF_ARM_FRAME_DEG, "knife hip: the handle crosses the palm, not down the forearm (%.0f deg off it, %.0f on the frame, at least %.0f and %.0f)" % [off_arm, absf(on_screen), KNIFE_OFF_ARM_DEG, KNIFE_OFF_ARM_FRAME_DEG],
		"pommel %s forearm %s on the frame; handle %s, forearm %s in the camera" % [(pommel_px - grip_px).normalized(), (elbow_px - wrist_px).normalized(), cam.basis.inverse() * -to_pommel, cam.basis.inverse() * forearm])
	check_knife_view(suite, tris, hand, cam, cam3d, index_w, k)


## The knife hip checks read off the frame: clear of the ability prompts, leaning in, the fist shown.
static func check_knife_view(suite: Node, tris: PackedVector3Array, hand: GSViewHand, cam: Transform3D, cam3d: Camera3D, index_w: Vector3, k: float) -> void:
	var cam_inv := cam.affine_inverse()
	var half := tan(deg_to_rad(cam3d.fov) * 0.5)
	var under := 0
	var top := Vector2(INF, INF)
	for v in tris:
		var c: Vector3 = cam_inv * v
		if c.z > -0.001:
			continue
		var s := frame_of(c, half)
		if s.y < top.y:
			top = s
		if ABILITY_PROMPTS.has_point(s):
			under += 1
	suite._check(under == 0, "knife hip: the blade stays clear of the ability prompts (%d of %d corners under them)" % [under, tris.size()], "tip at %s on the frame, prompts %s" % [top, ABILITY_PROMPTS])
	# Leaning toward the screen centre, not upright: the blade's tip left of the index finger on the frame.
	var lean := rad_to_deg(Vector2(0.0, -1.0).angle_to(top - frame_of(cam_inv * index_w, half)))
	suite._check(lean <= -KNIFE_LEAN_DEG, "knife hip: the blade leans toward the screen centre (%.0f deg from upright, at least %.0f to the left)" % [lean, KNIFE_LEAN_DEG], "tip %s" % top)
	var seen := ViewarmsScreen.hands(suite._client)
	var fist: Rect2 = seen.boxes.get(hand.name, Rect2(Vector2(INF, INF), Vector2.ONE))
	var shown := clampf((1.0 - fist.position.y) / maxf(fist.size.y, 0.001), 0.0, 1.0)
	suite._check(shown >= KNIFE_FIST_SHOWN, "knife hip: the fist shows on the frame (%.2f of its height above the bottom edge, at least %.2f)" % [shown, KNIFE_FIST_SHOWN], seen.line)


## A press swings the knife across the frame: filmed at the capture's melee wait, the 1218 judge saw one pose in 30
## frames (D1). The blade's tip must have moved on the frame by the time the capture shoots it, and at most it swings.
static func check_knife_swing(suite: Node) -> void:
	var vm: AwViewModel = suite._client.get("view_model")
	var cam3d := suite._client.get("player").camera as Camera3D
	var half := tan(deg_to_rad(cam3d.fov) * 0.5)
	var tip := func() -> Vector2:
		var cam_inv := cam3d.global_transform.affine_inverse()
		var top := Vector2(INF, INF)
		for v in suite._weapon_tris(vm.get(&"_weapon")):
			var c: Vector3 = cam_inv * v
			if c.z < -0.001:
				var f := frame_of(c, half)
				if f.y < top.y:
					top = f
		return top
	var rest: Vector2 = tip.call()
	var wait := ClipRules.swing_peak_wait()
	var me: Node = suite._client.get("player")
	# [uses, the capture clock when the first one landed]: the swing runs from the use, not from the press, so a loaded
	# host's frames between the two are not counted against it.
	var fired := [0, -1.0]
	var clock := [0.0]
	var on_used := func(o: GSWeaponOutcome) -> void:
		if o != null and o.used:
			fired[0] += 1
			if fired[1] < 0.0:
				fired[1] = clock[0]
	me.weapons.used.connect(on_used)
	Input.action_press(&"arena_fire")
	var gone := 0.0
	var at_wait := -1.0
	var most := 0.0
	var frames := 0
	while gone < 0.6 or frames < 10:
		await suite.get_tree().process_frame
		if frames == 2:
			Input.action_release(&"arena_fire")
		frames += 1
		var before := gone
		gone += suite.get_process_delta_time()
		clock[0] = before
		var moved: float = ((tip.call() as Vector2) - rest).length()
		# The widest the blade got in the window around the wait (a loaded host's frames land anywhere in it, and its
		# swing can start a frame or two after the use): the capture films the swing at its widest, not at one phase.
		var since: float = gone - float(fired[1]) if fired[1] >= 0.0 else -1.0
		if since >= wait * 0.8 and since <= wait + KNIFE_SWING_SLACK:
			at_wait = maxf(at_wait, moved)
		most = maxf(most, moved)
	Input.action_release(&"arena_fire")
	me.weapons.used.disconnect(on_used)
	suite._check(fired[0] > 0 and at_wait >= KNIFE_SWING_FRAME, "knife swing: the blade's tip has moved %.2f of the frame by the capture's wait (%.3f s, at least %.2f; %.2f at most)" % [at_wait, wait, KNIFE_SWING_FRAME, most],
		"rest %s, %d uses, %d frames over %.2f s" % [rest, fired[0], frames, gone])
	await suite._seconds(0.4)


## A camera-local point on the 16:9 frame, 0 to 1 across and down ([param half]: the tangent of half the field of view).
static func frame_of(c: Vector3, half: float) -> Vector2:
	return Vector2(0.5 + 0.5 * (c.x / -c.z) / (half * ViewarmsScreen.SCREEN_ASPECT), 0.5 - 0.5 * (c.y / -c.z) / half)



## A two-handed gun's support hand holds the drawn gun at the hip: its palm's centre within SUPPORT_CONTACT_M of the weapon's
## mesh, as seen from the eye at the arms' drawn depth. Reach and pixel compare the hand with its own target, so a target
## moved off the gun (in-view lift, flank shift) passed with the hand floating beside the handguard (footage 2026-12-17:
## quad launcher, rail rifle, shotgun, carbine, marksman). A palm up to SUPPORT_CUPPED_M off passes when the middle and
## index tips are within SUPPORT_TIP_M: fingers closed on a thin tube hold the palm a hand's thickness off (the shotgun).
static func check_support_contact(suite: Node, id: StringName) -> void:
	var arms: Node3D = suite._client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var vm: AwViewModel = suite._client.get("view_model")
	var hands := held.hands()
	if hands.size() < 2 or not hands[1].visible:
		print("  note  %s hip: no drawn support hand, contact not measured" % id)
		return
	var hand: GSViewHand = hands[1]
	var weapon: Node3D = vm.get(&"_weapon")
	var tris: PackedVector3Array = suite._weapon_tris(weapon)
	if not suite._check(not tris.is_empty(), "%s hip: the drawn gun has faces to hold" % id):
		return
	var grip: GSViewGrip = arms.get(&"_grip")
	var b := weapon.global_transform.basis.orthonormalized()
	var k: float = arms.get(&"_depth")
	var cam := (suite._client.get("player").camera as Camera3D).global_transform
	var seen := func(p: Vector3) -> Vector3: return cam * ((cam.affine_inverse() * p) * k)
	var points := {&"target": grip.support_world(), &"palm": hand.global_transform * Vector3(0.0, 0.05, 0.0),
		&"middle": hand.global_transform * hand.tip(&"middle"), &"index": hand.global_transform * hand.tip(&"index")}
	var dist := {}
	var line := "depth x%.2f" % k
	for key: StringName in points:
		var p: Vector3 = seen.call(points[key])
		var d: Vector3 = (suite._closest_on(tris, p) - p) / k
		line += " %s %.3f (%.3f,%.3f,%.3f)" % [key, d.length(), d.dot(b.x), d.dot(b.y), d.dot(b.z)]
		dist[key] = d.length()
	var palm: float = dist[&"palm"]
	var cupped: bool = palm <= SUPPORT_CUPPED_M and float(dist[&"middle"]) <= SUPPORT_TIP_M and float(dist[&"index"]) <= SUPPORT_TIP_M
	suite._check(palm <= SUPPORT_CONTACT_M or cupped, "%s hip: the support hand holds the gun's mesh (palm %.3f m off it, at most %.2f, or %.2f with both fingertips on it)" % [id, palm, SUPPORT_CONTACT_M, SUPPORT_CUPPED_M], line)
	# On the mesh is not on the fore-end: the launcher's support palm passed above while it lay under the firing grip, both
	# gloves stacked on the handle (FC footage 2026-12-18). The palm sits ahead of the firing grip along the barrel.
	var fwd := -b.z
	var ahead := (points[&"palm"] as Vector3 - grip.grip_world()).dot(fwd)
	var wanted := (grip.support_world() - grip.grip_world()).dot(fwd)
	if wanted > SUPPORT_AHEAD_MIN_M:
		suite._check(ahead >= wanted * SUPPORT_AHEAD_SHARE, "%s hip: the support palm is ahead of the firing grip along the barrel (%.3f m, at least %.0f%% of its target's %.3f)" % [id, ahead, SUPPORT_AHEAD_SHARE * 100.0, wanted])



extends RefCounted
## headless_viewarms' "a held burst keeps the gun on its hip line" measure, split out for the file size gate.

## The real match judge read the rifle "canted about 40 degrees up and out" while it fired from the hip (rm14, rm18 rifle D1;
## a 01:02 capture showed it too) while the hip pose itself, drawn at rest, sits where the hip hold plans it. Measured here on the
## real client, the real rig and the real recoil: the trigger held for BURST_S through the game's own fire key, the barrel's line
## (camera-local, so the camera's own climb is not counted) may turn at most TURN_MAX_DEG off its rest line, and the gun may roll
## at most ROLL_MAX_DEG about its barrel, on every drawn frame. A bore running into the screen reads a pitch about the grip two
## to three times as steep, so the line the player sees is bounded too: the grip-to-muzzle line on screen may climb at most
## CLIMB_MAX_DEG above its rest climb (rest about 30 degrees, so the held burst stays under the judge's 40 degree reading;
## the rifle climbed 15 above rest on 16 shots before automatics' drawn kick was capped).
const BURST_S := 1.5
const TURN_MAX_DEG := 12.0
const ROLL_MAX_DEG := 10.0
const CLIMB_MAX_DEG := 8.0


static func check(suite: Node, me: Node, id: StringName) -> void:
	var def: GSWeaponDef = AwWeaponCatalogue.table()[id]
	if def == null or def.fire_mode != GSWeaponDef.Fire.AUTO:
		return
	var s: Dictionary = await measure(suite, me)
	if not suite._check(s.n > 2, "%s burst: the gun fires from the hip (%d shots, %d frames)" % [id, s.shots, s.n]):
		return
	var cam: Camera3D = suite._client.get("player").camera
	print("  note  %s burst: viewport %s, camera fov %.0f" % [id, cam.get_viewport().get_visible_rect().size, cam.fov])
	print("  note  %s burst: %d shots, barrel turned %.1f deg (pitch %.1f, yaw %.1f), roll %.1f deg; pose kick %s; on screen the grip-to-muzzle line climbs %.1f deg at rest, %.1f at worst" % [id, s.shots, s.turn, s.pitch, s.yaw, s.roll, s.kick, s.slope_rest, s.slope])
	suite._check(s.turn <= TURN_MAX_DEG and s.roll <= ROLL_MAX_DEG,
		"%s burst: a held trigger keeps the gun on its hip line (barrel turns %.1f degrees off rest, at most %.0f; rolls %.1f, at most %.0f; %d shots)" % [id, s.turn, TURN_MAX_DEG, s.roll, ROLL_MAX_DEG, s.shots])
	var climb: float = absf(float(s.slope) - float(s.slope_rest))
	suite._check(climb <= CLIMB_MAX_DEG,
		"%s burst: on screen the gun's line stays near its hip cant (climbs %.1f degrees off its rest %.1f, at most %.0f; %d shots)" % [id, climb, s.slope_rest, CLIMB_MAX_DEG, s.shots])


## {n, shots, turn, pitch, yaw, roll, kick} over a BURST_S held trigger, the camera-local barrel line and up against their rest.
static func measure(suite: Node, me: Node) -> Dictionary:
	var vm: AwViewModel = suite._client.get("view_model")
	var camera: Camera3D = suite._client.get("player").camera
	var tree: SceneTree = suite.get_tree()
	var slot: Variant = me.arsenal.current()
	slot.magazine = maxi(slot.magazine, slot.def.magazine)
	var start: int = slot.magazine
	var rest := _frame(camera, vm)
	var slope_rest := _slope(camera, vm)
	var best := {"n": 0, "shots": 0, "turn": 0.0, "pitch": 0.0, "yaw": 0.0, "roll": 0.0, "kick": Vector3.ZERO, "slope_rest": slope_rest, "slope": slope_rest}
	Input.action_press(&"arena_fire")
	var until := Time.get_ticks_msec() + int(BURST_S * 1000.0)
	while Time.get_ticks_msec() < until:
		await tree.process_frame
		await tree.create_timer(0.0).timeout
		var at := _frame(camera, vm)
		best.n += 1
		var line: Vector3 = -at.z
		var was: Vector3 = -rest.z
		best.turn = maxf(best.turn, rad_to_deg(was.angle_to(line)))
		best.pitch = maxf(best.pitch, absf(rad_to_deg(asin(clampf(line.y, -1.0, 1.0)) - asin(clampf(was.y, -1.0, 1.0)))))
		best.yaw = maxf(best.yaw, absf(rad_to_deg(atan2(-line.x, -line.z) - atan2(-was.x, -was.z))))
		# Roll: the gun's up about its own barrel, after turning the rest frame onto the drawn barrel.
		var onto := Basis(Quaternion(was, line)) * rest
		best.roll = maxf(best.roll, absf(rad_to_deg(onto.y.signed_angle_to(at.y, line))))
		var sl := _slope(camera, vm)
		if absf(sl - slope_rest) > absf(float(best.slope) - slope_rest):
			best.slope = sl
		var pose: Variant = vm.get(&"_pose")
		var k: Vector3 = pose.get(&"_kick_rotation") if pose != null else Vector3.ZERO
		if k.length() > (best.kick as Vector3).length():
			best.kick = k
	Input.action_release(&"arena_fire")
	best.shots = start - int(me.arsenal.current().magazine) if me.arsenal.current() != null else 0
	await suite._seconds(1.0)
	return best


## The drawn gun's basis in the camera's frame, orthonormal.
static func _frame(camera: Camera3D, vm: AwViewModel) -> Basis:
	return (camera.global_basis.inverse() * vm.weapon_node().global_basis).orthonormalized()


## The drawn grip-to-muzzle line's climb on the screen, degrees above level (pixels, so the aspect is the viewport's).
static func _slope(camera: Camera3D, vm: AwViewModel) -> float:
	var grip := camera.unproject_position(vm.weapon_node().global_position)
	var muzzle := camera.unproject_position(vm.muzzle_transform().origin)
	var d := muzzle - grip
	return rad_to_deg(atan2(-d.y, absf(d.x)))

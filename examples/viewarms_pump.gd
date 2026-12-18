extends RefCounted
## headless_viewarms' "is the pump stroke seen on the screen" measure, split out for the file size gate.

## The real match judge never saw the shotgun pump in its fifth-of-a-second frames (FC judge rm11 and rm12, shotgun D2/D3)
## while the fcw selftest passed: the fore-end did go back (capture log: _cycle_back 1.0 on two frames after each shot), but
## it slides along the line of sight, so on the real client's screen the fore-end and the glove on it moved about 6% of the
## screen's height, which reads as a gun held still. Measured here on the real client, the real camera and the real arms:
## the fore-end's centre and the support glove must each travel at least STROKE_SHARE of the screen's height from where
## they rest, and stay at least half of that away for HELD_S, so two 5 fps frames catch the stroke.
## rm16 shotgun D1/D2: 18%, reached by bringing the whole gun 0.14 m in and 0.17 m down for the whole cycle, read as a second,
## toy-sized gun pitched up at the bottom centre, and the stroke still went unseen (D9). The gun now dips less and only while the
## fore-end is back, and its firing grip may travel at most GRIP_MOST of the screen's height, so the dip never becomes a pose.
const STROKE_SHARE := 0.18  # rm15 shotgun D4: 13% was not seen at the real match's 4 fps; never loosened (rm16 D1: reach it with the stroke, not a second pose)
const GRIP_MOST := 0.2
const HELD_S := 0.3
## ...but the gun is never flung: at a 30 degree tilt the next real match read each shot as the gun thrown about 40 degrees up, the
## muzzle at the top of the screen (rm13 shotgun D1), and at 22 degrees of roll plus 12 of tilt still about 40 (rm14 shotgun D1).
## The pump is now a translation only, so the barrel's line may turn at most TURN_MAX_DEG from its rest line: the shot's kick.
const TURN_MAX_DEG := 12.0


static func check(suite: Node, id: StringName) -> void:
	var vm: AwViewModel = suite._client.get("view_model")
	var art: AwWeaponVisual = vm.get(&"_art") if vm != null else null
	if art == null or art.cycle_style != &"pump":
		return
	var s: Dictionary = await measure(suite, vm, art)
	if not suite._check(not s.is_empty(), "%s hip: the pump and the support glove are drawn" % id):
		return
	suite._check(s.turn <= TURN_MAX_DEG, "%s pump: the gun is worked, not flung, after a shot (the barrel turns %.0f degrees from rest, at most %.0f)" % [id, s.turn, TURN_MAX_DEG])
	suite._check(s.part >= STROKE_SHARE and s.hand >= STROKE_SHARE and s.held >= HELD_S,
		"%s pump: the fore-end and the glove on it travel across the screen after a shot (fore-end %.0f%%, glove %.0f%% of the screen's height, at least %.0f%%; %.2f s at least half way, at least %.2f s)" % [id, s.part * 100.0, s.hand * 100.0, STROKE_SHARE * 100.0, s.held, HELD_S])
	suite._check(s.grip <= GRIP_MOST, "%s pump: the gun dips, it is not moved to a second pose (the firing grip travels %.0f%% of the screen's height, at most %.0f%%)" % [id, s.grip * 100.0, GRIP_MOST * 100.0])


## {part, hand, held, turn, grip} after one shot at the gun's own fire interval, or {} when no pump or support hand is drawn.
static func measure(suite: Node, vm: AwViewModel, art: AwWeaponVisual) -> Dictionary:
	var part := vm.weapon_node().find_child(String(art.bolt_node), true, false) as MeshInstance3D
	var held: GSPlayerViewArms = (suite._client.get("view_arms") as Node3D).get(&"arms")
	var hands := held.hands()
	if part == null or hands.size() < 2 or not hands[1].is_visible_in_tree():
		return {}
	var camera: Camera3D = suite._client.get("player").camera
	var tall := float(camera.get_viewport().get_visible_rect().size.y)
	var rest := _drawn(camera, part, hands[1])
	var grip_rest := camera.unproject_position(hands[0].global_position)
	var rest_line := _line(camera, vm)
	var shot := GSWeaponOutcome.of(GSWeaponOutcome.KIND_SHOT)
	shot.used = true
	vm.on_used(shot)
	var best := {"part": 0.0, "hand": 0.0, "held": 0.0, "turn": 0.0, "grip": 0.0}
	var tree: SceneTree = suite.get_tree()
	var last := Time.get_ticks_msec()
	var half := false
	for _frame in 600:
		if float(vm.get(&"_cycle_t")) < 0.0:
			break
		await tree.process_frame
		var now := Time.get_ticks_msec()
		var at := _drawn(camera, part, hands[1])
		var p: float = at[0].distance_to(rest[0]) / tall
		var h: float = at[1].distance_to(rest[1]) / tall
		best.part = maxf(best.part, p)
		best.hand = maxf(best.hand, h)
		best.grip = maxf(best.grip, camera.unproject_position(hands[0].global_position).distance_to(grip_rest) / tall)
		best.turn = maxf(best.turn, rad_to_deg(rest_line.angle_to(_line(camera, vm))))
		if half:
			best.held += float(now - last) / 1000.0
		half = p >= STROKE_SHARE * 0.5 and h >= STROKE_SHARE * 0.5
		last = now
	return best


## The gun's barrel line (its -Z) in the camera's frame.
static func _line(camera: Camera3D, vm: AwViewModel) -> Vector3:
	return camera.global_basis.inverse() * -(vm.weapon_node().global_basis.z.normalized())


static func _drawn(camera: Camera3D, part: MeshInstance3D, hand: Node3D) -> Array[Vector2]:
	var centre := part.global_transform * part.get_aabb().get_center()
	return [camera.unproject_position(centre), camera.unproject_position(hand.global_position)]

extends RefCounted
## headless_viewarms' hands-on-screen measure, split out for the file size gate.

## On a 16:9 view (0..1, y down): every knuckle of both hands left of the HUD's right column (the weapon slots and the ammo
## panel start 1110 px across a 1280 px window) and above the bottom edge. The revolver's hands sat at x 0.78-0.91,
## y 0.85-0.99, under the slots and cut by the edge, so the judge read them as flat paddles beside a grip it could not
## see (real_match round 14).
const SCREEN_ASPECT := 16.0 / 9.0
const HUD_COLUMN_X := 1110.0 / 1280.0
const SCREEN_BOTTOM_Y := 0.97


## Both hands' knuckles (every finger's first joint) and wrists, projected through the eye's lens on a 16:9 view:
## {most: the largest x and y of any point (INF for a point behind the eye), line: each hand's box}. [param firing_only]
## measures the firing hand alone: a one-handed knife leaves the free hand down out of the view on purpose.
static func hands(client: Node, firing_only := false) -> Dictionary:
	return hands_of((client.get("view_arms") as Node3D).get(&"arms"), client.get("player").camera, firing_only)


## [method hands] for any arm rig and lens (the kill view's replay camera too).
static func hands_of(held: GSPlayerViewArms, camera: Camera3D, firing_only := false) -> Dictionary:
	var to_cam := camera.global_transform.affine_inverse()
	var half := tan(deg_to_rad(camera.fov) * 0.5)
	var most := Vector2(-INF, -INF)
	var least := Vector2(INF, INF)
	var boxes := {}
	var line := ""
	for hand: GSViewHand in held.hands().slice(0, 1 if firing_only else 2):
		var skeleton: Skeleton3D = hand.get(&"_skeleton")
		var points: Array[Vector3] = [hand.global_position]
		for chain: Array in hand.get(&"_joints"):
			points.append(skeleton.global_transform * skeleton.get_bone_global_pose(int(chain[0])).origin)
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in points:
			var c := to_cam * p
			if c.z > -0.001:
				hi = Vector2(INF, INF)
				continue
			var s := Vector2(0.5 + 0.5 * (c.x / -c.z) / (half * SCREEN_ASPECT), 0.5 - 0.5 * (c.y / -c.z) / half)
			lo = lo.min(s)
			hi = hi.max(s)
		most = most.max(hi)
		least = least.min(lo)
		boxes[hand.name] = Rect2(lo, hi - lo)
		line += " %s x %.2f-%.2f y %.2f-%.2f" % [hand.name, lo.x, hi.x, lo.y, hi.y]
	return {"most": most, "least": least, "boxes": boxes, "line": line}


static func on_screen(most: Vector2) -> bool:
	return most.x <= HUD_COLUMN_X and most.y <= SCREEN_BOTTOM_Y


## Keeps in [param worst] the frame whose hands sat furthest off the frame ({off, line, n, out, phases}): [code]phases[/code]
## counts the frames off it by the reload sequence's phase, so a miss names the step that leaves the frame.
static func worst(client: Node, worst: Dictionary) -> void:
	var now := hands(client)
	var most: Vector2 = now.most
	var off := maxf(most.x - HUD_COLUMN_X, most.y - SCREEN_BOTTOM_Y)
	var vm: Node = client.get("view_model")
	var seq: Variant = vm.get(&"_seq") if vm != null else null
	var phase := str((seq as Object).call(&"phase_at", float(vm.get(&"_reload_fraction")))) if seq is Object else "-"
	worst.n = int(worst.get("n", 0)) + 1
	if not on_screen(most):
		worst.out = int(worst.get("out", 0)) + 1
		var phases: Dictionary = worst.get_or_add("phases", {})
		phases[phase] = int(phases.get(phase, 0)) + 1
	if off > float(worst.get("off", -INF)):
		worst.off = off
		worst.line = "%s in %s" % [now.line, phase]

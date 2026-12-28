extends RefCounted

## The Rail Rifle carried by a body driven the way tools/real_match.sh drives its own player: real game ticks and a real [method FcPlayer.present]
## each frame, the charge_rifle really in the arsenal, and the keys real_match holds for its `crouch` and `sprint` clips.

const FcPlayer := preload("../game/fc_player.gd")
const FigureCarry := preload("headless_figure_carry.gd")

const STEP := 1.0 / 64.0
## Game ticks per real_match frame: it saves first person, waits BEHIND_WAIT (0.2 s), saves behind, waits FRAME_GAP (0.1 s).
const FRAME_TICKS := 19
## real_match's ACTION_EVERY: the crouch clip holds Duck on four frames of five; the sprint clip holds Shift (FC 8a4216e7).
const ACTION_EVERY := 5
const FRAMES := 30
## The most the Rail Rifle's muzzle may point up at the ready (degrees): a carry is not a gun thrown over the head.
const MAX_RAIL_UP_DEG := 25.0
## A sprint is an upright run: the hips at least this share of their standing height (a deep crouch-lunge with the knee near
## the floor is not a sprint).
const MIN_SPRINT_HIPS := 0.85
## Ticks the sprint key has been down before the hips are judged as a sprint's: the figure is told a tick later and eases in
## over GSHumanoidFigure.SPRINT_SECONDS (0.2 s), and until then it is still the run it was.
const SPRINT_IN_TICKS := 14
## Nothing of the carried gun more than this share of the standing hips below the drawn hips: a gun hung muzzle-down by the knees, or a stock through
## the thigh, reaches below it (sprint judge D3, D4; crouch judge D2). Measured from the drawn hips, not the floor: a slide or a deep crouch lowers
## the whole body, and the gun with it.
const MAX_GUN_BELOW_HIPS := 0.10
## The view switch drive: ticks your own body is drawn in first person, ticks then seen from behind (past the carry's
## 0.15 s ease), and how many times.
const OWN_TICKS := 14
const SEEN_TICKS := 12
const SWITCHES := 2
## Frames after spawning before the carry is judged (the deploy).
const SETTLE_TICKS := 48

var suite: GSGameCheckSuite
var game: Node


func _init(p_suite: GSGameCheckSuite, p_game: Node) -> void:
	suite = p_suite
	game = p_game


func run(target: FcPlayer) -> void:
	print("arena: the Rail Rifle carried through real_match's crouch and sprint drives")
	var id := &"charge_rifle"
	var given := target.arsenal.give(id)
	if not suite._check(given.ok, "%s is given to the driven body" % id, str(given.error.message if not given.ok else "")):
		return
	game.player_for(1).controller.teleport(Vector3(60.0, 0.05, 60.0), 0.0, 0.0)
	# In the open, then along the west perimeter wall's inner face (x = -150), 1 m off it, where the clip ran.
	for place: Array in [["open", Vector3(-100.0, 0.05, 100.0)], ["by a wall", Vector3(-149.0, 0.05, 100.0)]]:
		for action: String in ["crouch", "sprint"]:
			await _drive(target, id, action, place[0], place[1])
	await _view_switch(target, id)


## Your own view switched from first person (your own body drawn under the eye, its arms hidden) to third person, as
## real_match's aim drive and the view key do: the gun is carried at once. Arms solved collapsed there eased
## into third person as a gun swung from over the head to the knees, the support hand off it (nightly 25196).
func _view_switch(target: FcPlayer, id: StringName) -> void:
	target.controller.teleport(Vector3(-100.0, 0.05, 100.0), 0.0, 0.0)
	var worst := {"top": -INF, "down": -INF, "up": -INF, "gap": 0.0}
	var judged := 0
	# Your own body is only drawn under a current camera: without it both views fall to the hidden-body path.
	var was := suite.get_viewport().get_camera_3d()
	var had := target.camera != null
	if not had:
		target.attach_camera()
	target.camera.make_current()
	for t in SETTLE_TICKS + SWITCHES * (OWN_TICKS + SEEN_TICKS):
		var k := (t - SETTLE_TICKS) % (OWN_TICKS + SEEN_TICKS)
		var seen := t < SETTLE_TICKS or k >= OWN_TICKS
		target.third_person = seen
		var cmd := GSFpsCommand.new()
		cmd.yaw = target.controller.state.yaw
		game.tick({1: [GSFpsCommand.new(), GSWeaponCommand.new()], 2: [cmd, GSWeaponCommand.new()]})
		target.present(STEP)
		target.present_own_body(2)
		await suite.get_tree().process_frame
		# The switch frame itself is not judged: it was posed before the view changed.
		if t < SETTLE_TICKS or not seen or k == OWN_TICKS or target.held.equipped() != id:
			continue
		var m := _measure(target)
		judged += 1
		worst.top = maxf(worst.top, m.top)
		worst.down = maxf(worst.down, m.down)
		worst.up = maxf(worst.up, -m.down)
		worst.gap = maxf(worst.gap, m.gap)
	target.third_person = true
	if not had:
		target.camera.free()
		target.camera = null
	if was != null:
		was.make_current()
	suite._check(judged == SWITCHES * (SEEN_TICKS - 1) and worst.top > -INF and worst.top < FigureCarry.MAX_TOP_OVER_SHOULDER_M and worst.down < FigureCarry.MAX_RAIL_DOWN_DEG \
		and worst.up < MAX_RAIL_UP_DEG and worst.gap < FigureCarry.MAX_SUPPORT_GAP_M,
		"first person to third: the gun carried in both hands after the switch frame (%d frames; top %.3f m over the shoulder, muzzle %.0f down / %.0f up, support %.3f m off)" % [
			judged, worst.top, worst.down, worst.up, worst.gap])


func _drive(target: FcPlayer, id: StringName, action: String, place: String, at: Vector3) -> void:
	target.controller.teleport(at, 0.0, 0.0)
	target.hold(int(target.arsenal.catalogue.get_def(id).slot))
	var name := "%s %s" % [action, place]
	var worst := {"top": -INF, "down": -INF, "up": -INF, "gap": 0.0, "hips": INF, "low": INF, "knee": INF}
	var stand_hips := _standing_hips(target)
	var bad := 0
	var judged := 0
	var first_bad := ""
	for t in SETTLE_TICKS + FRAMES * FRAME_TICKS:
		var i := maxi(t - SETTLE_TICKS, 0) / FRAME_TICKS
		var cmd := GSFpsCommand.new()
		cmd.yaw = target.controller.state.yaw
		cmd.move = Vector2(0, 1)
		if t >= SETTLE_TICKS:
			if action == "crouch":
				cmd.buttons = GSFpsCommand.BUTTON_CROUCH if i % ACTION_EVERY < ACTION_EVERY - 1 else 0
			else:
				cmd.buttons = GSFpsCommand.BUTTON_SPRINT
		game.tick({1: [GSFpsCommand.new(), GSWeaponCommand.new()], 2: [cmd, GSWeaponCommand.new()]})
		target.present(STEP)
		await suite.get_tree().process_frame
		if t < SETTLE_TICKS or target.held.equipped() != id:
			continue
		var m := _measure(target)
		judged += 1
		worst.top = maxf(worst.top, m.top)
		worst.down = maxf(worst.down, m.down)
		worst.up = maxf(worst.up, -m.down)
		worst.gap = maxf(worst.gap, m.gap)
		var hips: float = m.hips / stand_hips
		var low: float = m.low / stand_hips
		worst.low = minf(worst.low, low - hips)
		var sprinting: bool = action == "sprint" and t >= SETTLE_TICKS + SPRINT_IN_TICKS and target.controller.state.sprinting and not target._drawn_sliding(target.controller.state)
		if sprinting:
			worst.hips = minf(worst.hips, hips)
			worst.knee = minf(worst.knee, m.knee)
		var wrong: bool = m.top >= FigureCarry.MAX_TOP_OVER_SHOULDER_M or m.down >= FigureCarry.MAX_RAIL_DOWN_DEG \
			or -m.down >= MAX_RAIL_UP_DEG or m.gap >= FigureCarry.MAX_SUPPORT_GAP_M or low < hips - MAX_GUN_BELOW_HIPS \
			or (sprinting and hips < MIN_SPRINT_HIPS)
		if wrong:
			bad += 1
		if (wrong and bad <= 6) or t % FRAME_TICKS == 0:
			var line := "    %s t%d f%d%s: hips %.2f knee %.2f low %.2f %s" % [name, t, i, " BAD" if wrong else "", hips, m.knee, low, _line(target, m)]
			print(line)
			if wrong and first_bad == "":
				first_bad = line.strip_edges()
	print("  rail driven %s: %d of %d frames wrong; gun top %.3f m over the shoulder, muzzle %.0f down / %.0f up, support %.3f m off, sprint hips %.2f knee %.2f, gun low %+.2f over the hips" % [
		name, bad, judged, worst.top, worst.down, worst.up, worst.gap, worst.hips, worst.knee, worst.low])
	suite._check(judged >= FRAMES * FRAME_TICKS / 2, "rail driven %s: the Rail Rifle is drawn in the hand" % name, "%d frames" % judged)
	suite._check(bad == 0, "rail driven %s: carried at the ready every frame (top under %.2f m, muzzle under %.0f down and %.0f up, support under %.2f m, gun at most %.2f under the hips, sprint hips over %.2f)" % [
		name, FigureCarry.MAX_TOP_OVER_SHOULDER_M, FigureCarry.MAX_RAIL_DOWN_DEG, MAX_RAIL_UP_DEG, FigureCarry.MAX_SUPPORT_GAP_M,
		MAX_GUN_BELOW_HIPS, MIN_SPRINT_HIPS],
		"%d of %d frames; first %s" % [bad, judged, first_bad])


## The gun top over the gun shoulder (metres), the muzzle's angle below level (degrees, negative up), the support gap.
func _measure(target: FcPlayer) -> Dictionary:
	var fig: Node3D = target.figure
	var held := target.held as AwWorldModel
	var sk: Skeleton3D = fig.skeleton()
	var inv: Transform3D = fig.global_transform.affine_inverse()
	var mz: Transform3D = inv * held.muzzle_transform()
	var down := rad_to_deg(asin(clampf(-(-mz.basis.z).normalized().y, -1.0, 1.0)))
	var shoulder: Vector3 = inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("UpperArm.R"))).origin
	var top := -INF
	var low := INF
	for mi: MeshInstance3D in held.find_children("*", "MeshInstance3D", true, false):
		if not mi.is_visible_in_tree() or mi.top_level or mi.mesh == null:
			continue
		var aabb: AABB = mi.get_aabb()
		var xf: Transform3D = inv * mi.global_transform
		var box := -INF
		var floor_box := INF
		for k in 8:
			box = maxf(box, (xf * aabb.get_endpoint(k)).y - shoulder.y)
			floor_box = minf(floor_box, (xf * aabb.get_endpoint(k)).y)
		if floor_box < low:
			for v: Vector3 in mi.mesh.get_faces():
				low = minf(low, (xf * v).y)
		if box < FigureCarry.MAX_TOP_OVER_SHOULDER_M:
			top = maxf(top, box)
			continue
		# The box's corners stand above the mesh once it turns: only a box over the line is measured face by face.
		for v: Vector3 in mi.mesh.get_faces():
			top = maxf(top, (xf * v).y - shoulder.y)
	var hips: float = (inv * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Hips"))).origin).y
	return {"top": top, "down": down, "gap": FigureCarry._support_gap(fig, held), "hips": hips, "low": low, "knee": lowest_knee(fig)}


## The lower knee's height over the figure's origin against its standing height: a sprint stride's trailing knee stays
## well off the floor, a lunge drops it to the floor.
static func lowest_knee(fig: Node3D) -> float:
	var sk: Skeleton3D = fig.skeleton()
	var inv: Transform3D = fig.global_transform.affine_inverse()
	var out := INF
	for bone: String in ["LowerLeg.L", "LowerLeg.R"]:
		var b := sk.find_bone(bone)
		if b < 0:
			continue
		var rest := maxf((inv * (sk.global_transform * sk.get_bone_global_rest(b))).origin.y, 0.05)
		out = minf(out, (inv * (sk.global_transform * sk.get_bone_global_pose(b))).origin.y / rest)
	return out


## The Hips bone's height over the figure's origin in its rest pose (standing), the yardstick for the sprint and the gun's low point.
func _standing_hips(target: FcPlayer) -> float:
	var sk: Skeleton3D = target.figure.skeleton()
	var inv: Transform3D = target.figure.global_transform.affine_inverse()
	var hips := sk.find_bone("Hips")
	return maxf((inv * (sk.global_transform * sk.get_bone_global_rest(hips))).origin.y, 0.1)


func _line(target: FcPlayer, m: Dictionary) -> String:
	var fig: Node3D = target.figure
	var st: GSFpsState = target.controller.state
	var carry: Object = fig.carry
	return "state %s clip %s overlay %s crouch %.2f speed %.1f slide %s ground %s wall %s sprint %.2f port %s top %.3f down %.0f gap %.3f aim %.2f raised %s swap %.2f wall_pull %.2f" % [
		fig.state, fig.clip, fig.overlay, fig.crouch_amount, Vector2(st.velocity.x, st.velocity.z).length(), target._drawn_sliding(st),
		st.is_grounded(), st.is_wall_running(), fig._sprint, fig._wall_hit, m.top, m.down, m.gap, carry.aim, carry.raised, carry.swap, carry.wall_pull]



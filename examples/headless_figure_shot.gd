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


## Somebody else switching guns keeps the carry pose, so the gun stays in the hands: hidden while switching, the judge saw a
## swat's hands empty for about 10 frames with a muzzle spark at the chest (2026-12-17). Told and untold, as the gate does.
func run_switch(target: FcPlayer) -> void:
	var held := target.held as AwWorldModel
	var _e := held.equip(AwWeaponArtTable.get_art(&"rifle"))
	held.visible = true
	target._tell_held(&"rifle", 1 | 8, 0.0)
	var told := held.visible
	held.visible = true
	target._held_untold(1 | 8)
	var untold := held.visible
	target._tell_held(&"rifle", 8, 0.0)
	suite._check(told and untold and held.visible,
			"a remote body switching guns keeps its gun in the hands (told %s, untold %s, after %s)" % [told, untold, held.visible])


## Somebody else's SMG carried at the thigh, barrel to the floor, fires: the tracer starts at the drawn muzzle (within the
## model's aim_muzzle_reach of the eye) and flies where they look, not along the floor-pointing barrel.
func run_aim(target: FcPlayer) -> void:
	var held := target.held as AwWorldModel
	var art: AwWeaponVisual = AwWeaponArtTable.get_art(&"smg")
	if not suite._check(art != null and (target._held_hooks & FcPlayer.HELD_SHOT_AIM) != 0,
			"the held gun takes the carrier's aim for its shots (fc-weapons on_fired_at)"):
		return
	var _e := held.equip(art)
	held.visible = true
	held.effects = true
	await suite.get_tree().process_frame
	target.controller.state.yaw = 30.0
	target.controller.state.pitch = -5.0
	var keep := held.transform
	var eye := target.muzzle_position()
	var aim := target.shot_aim()
	held.global_transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), eye - Vector3(0.0, 1.0, 0.0))
	var fx := held._shot_fx()
	var before := fx.tracer_count()
	target._held_fired(1, AwWeaponNet.KIND_SHOT)
	var from := Vector3.INF
	var to := Vector3.INF
	for live: Dictionary in fx._live:
		if live["kind"] == &"tracer":
			from = live["from"]
			to = live["to"]
	var along := (from - eye).dot(aim) if from.is_finite() else -1.0
	var off := (from - eye).length() if from.is_finite() else INF
	var dir := (to - from).normalized() if from.is_finite() else Vector3.ZERO
	suite._check(fx.tracer_count() == before + 1 and along >= 0.0 and off <= held.aim_muzzle_reach and dir.dot(aim) > 0.99,
			"a remote SMG carried barrel-down fires its tracer from the drawn muzzle (%.2f m ahead of the eye, %.2f m from it) along the aim (dot %.3f), not at the floor" % [along, off, dir.dot(aim)])
	_burst_follows_recoil(target, fx, aim)
	_fire_budget_spreads(target, fx)
	_figure_budget_spreads(target)
	# Put the gun and the look back for whatever runs next.
	held.transform = keep
	target.controller.state.yaw = 0.0
	target.controller.state.pitch = 0.0


## With recoil patterns on, the server turns a burst's later bullets by the kick's residue while the shooter pulls the view
## down: the remote tracer must follow the bullet (above the view), or a held burst draws into the floor (FC judge, LMG).
func _burst_follows_recoil(target: FcPlayer, fx: Object, aim: Vector3) -> void:
	var keep: GSWeaponRecoilRules = target.arsenal.recoil_rules
	var rules := GSWeaponRecoilRules.new()
	rules.enabled = true
	target.arsenal.recoil_rules = rules
	target._shot_recoil = null
	for i in 4:
		target._held_fired(1, AwWeaponNet.KIND_SHOT)
	var dir := Vector3.ZERO
	for live: Dictionary in fx._live:
		if live["kind"] == &"tracer":
			dir = (Vector3(live["to"]) - Vector3(live["from"])).normalized()
	target.arsenal.recoil_rules = keep
	target._shot_recoil = null
	var up := rad_to_deg(asin(clampf(dir.y, -1.0, 1.0)) - asin(clampf(aim.y, -1.0, 1.0)))
	suite._check(up > 0.2 and dir.dot(aim) > 0.98,
			"a remote SMG's fourth round in a burst draws its tracer %.2f deg above the view, where the server's recoil turned the bullet (above 0.2, dot %.3f)" % [up, dir.dot(aim)])


## A snapshot that covers many shooters used to draw every shot in one frame (the 64-bot p95 tail): with a budget the first shot
## is drawn, the rest wait for later frames, and none waits past cl_fire_max_wait; budget 0 draws all at once.
func _fire_budget_spreads(target: FcPlayer, fx: Object) -> void:
	var keep_budget := FcPlayer.fire_budget_usec
	var keep_wait := FcPlayer.fire_max_wait
	var shots := 6
	FcPlayer.fire_budget_usec = 0
	var before: int = fx.tracer_count()
	FcPlayer.open_fire_batch()
	for i in shots:
		target._held_fired(1, AwWeaponNet.KIND_SHOT)
	var held_back: int = fx.tracer_count() - before
	FcPlayer.flush_fired()
	var all_at_once: int = fx.tracer_count() - before
	FcPlayer.fire_budget_usec = 1
	FcPlayer.fire_max_wait = 3
	before = fx.tracer_count()
	FcPlayer.open_fire_batch()
	for i in shots:
		target._held_fired(1, AwWeaponNet.KIND_SHOT)
	FcPlayer.flush_fired()
	var first: int = fx.tracer_count() - before
	var frames := 1
	while not FcPlayer._q_fired.is_empty() and frames < 10:
		FcPlayer.flush_fired()
		frames += 1
	var total: int = fx.tracer_count() - before
	FcPlayer.fire_budget_usec = keep_budget
	FcPlayer.fire_max_wait = keep_wait
	suite._check(held_back == 0 and all_at_once > 1,
			"shots held in a batch draw nothing until the flush, and a budget of 0 draws all of them there (%d held back, %d drawn)" % [held_back, all_at_once])
	suite._check(first >= 1 and first < all_at_once and FcPlayer._q_fired.is_empty() and frames <= 3,
			"a 1 us budget draws the first shot at once (%d of %d), the rest within cl_fire_max_wait frames (%d flushes, %d drawn, %d still held)" % [first, all_at_once, frames, total, FcPlayer._q_fired.size()])


## The same for the figure batch: with a budget the first chunk steps at once, the rest carry, every queued step runs exactly once
## with its own delta within cl_figure_max_wait frames, and budget 0 steps them all in the frame. A counting stand-in replaces the native batch.
func _figure_budget_spreads(target: FcPlayer) -> void:
	var stub := GDScript.new()
	stub.source_code = "extends RefCounted\nstatic var steps := 0\nstatic var calls := 0\nstatic var delta := 0.0\nstatic func animate_all(figs: Array, speeds: PackedFloat64Array, deltas: PackedFloat64Array) -> void:\n\tcalls += 1\n\tsteps += figs.size()\n\tfor d in deltas:\n\t\tdelta += d\n"
	var _r := stub.reload()
	var keep := [FcPlayer.figure_batch, FcPlayer._batch_script, FcPlayer.figure_budget_usec, FcPlayer.figure_max_wait]
	FcPlayer._batch_script = stub
	FcPlayer.figure_batch = true
	var n := 20
	var results: Array = []
	for budget: int in [0, 1]:
		FcPlayer.figure_budget_usec = budget
		FcPlayer.figure_max_wait = 3
		stub.set(&"steps", 0)
		stub.set(&"calls", 0)
		stub.set(&"delta", 0.0)
		FcPlayer.open_figure_batch()
		for i in n:
			target._step_figure(1.0, 1.0 / 60.0)
		FcPlayer.close_figure_batch()
		var first: int = stub.get(&"steps")
		var frames := 1
		while int(stub.get(&"steps")) < n and frames < 10:
			FcPlayer.open_figure_batch()
			FcPlayer.close_figure_batch()
			frames += 1
		results.append([first, frames, int(stub.get(&"steps")), float(stub.get(&"delta")), int(stub.get(&"calls"))])
	FcPlayer.figure_batch = keep[0]
	FcPlayer._batch_script = keep[1]
	FcPlayer.figure_budget_usec = keep[2]
	FcPlayer.figure_max_wait = keep[3]
	suite._check(results[0][0] == n and results[0][4] == 1,
			"a figure budget of 0 steps all %d queued figures in one batch call (%d stepped, %d calls)" % [n, results[0][0], results[0][4]])
	suite._check(results[1][0] >= 1 and results[1][0] < n and results[1][1] <= 3 and results[1][2] == n and absf(results[1][3] - n / 60.0) < 1e-6,
			"a 1 us figure budget steps a first chunk (%d of %d), the rest within cl_figure_max_wait frames (%d frames), each once, the whole delta kept (%.4f s of %.4f)" % [results[1][0], n, results[1][1], results[1][3], n / 60.0])

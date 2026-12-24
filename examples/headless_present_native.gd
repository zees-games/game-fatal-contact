extends GSGameCheckSuite

const FcPlayer := preload("../game/fc_player.gd")

## The native present pass (one GSSimPresentLod call a frame) judges every remote body as FcPlayer.present_lod does: three seeded crowds,
## presented by the script, by the native codes and by the native thinning (FcPlayer.present_crowd), keep the same thinning counters and animation
## gates every frame. FAILS without GSSimPresentLod or its schedule. Run: ./game.sh --no-parse test headless_present_native

const FcTeamBodies := preload("../game/fc_team_bodies.gd")
const BODIES := 200
const FRAMES := 40



func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	print("game-fatal-contact: the native present pass matches the script's")
	_run.call_deferred()


func _crowd(root: Node, spots: Array) -> Array:
	var out: Array = []
	for at: Vector3 in spots:
		var p := FcPlayer.new()
		root.add_child(p)
		p.global_position = at
		out.append(p)
	return out


func _state(bodies: Array) -> Array:
	var s: Array = []
	for p: FcPlayer in bodies:
		s.append([p.get("_lod_frames"), snappedf(p.get("_lod_delta") as float, 0.00001), p.get("_anim_min_dt")])
	return s


## The native thinning's record of each body, in [method _state]'s shape; a presented body's gate as the script left it.
func _scheduled_state(bodies: Array) -> Array:
	var s: Array = []
	for p: FcPlayer in bodies:
		var slot: PackedFloat64Array = FcPlayer._crowd_lod.slot_state(p.get_instance_id())
		if slot.is_empty():
			s.append(["no slot"])
			continue
		s.append([int(slot[0]), snappedf(slot[1], 0.00001), p.get("_anim_min_dt") if slot[0] == 0.0 else null])
	return s


## [method _state] with the gate only where the body presented this frame (the native thinning leaves a skipped body's alone).
func _presented_state(bodies: Array) -> Array:
	var s := _state(bodies)
	for row: Array in s:
		if row[0] != 0:
			row[2] = null
	return s


func _parity(frustum_on: bool, label: String) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261125
	var spots: Array = []
	for _i in BODIES:
		var r := pow(rng.randf(), 1.6) * 520.0
		var a := rng.randf() * TAU
		spots.append(Vector3(cos(a) * r, rng.randf_range(-3.0, 30.0), sin(a) * r))
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3(rng.randf_range(-20, 20), 1.7, rng.randf_range(-20, 20))
	cam.look_at(cam.global_position + Vector3(rng.randf_range(-1, 1), 0.0, rng.randf_range(-1, 1)).normalized() + Vector3.UP * 0.05)
	var script_crowd := _crowd(root, spots)
	var native_crowd := _crowd(root, spots)
	var scheduled := FcPlayer._crowd_lod != null and FcPlayer._crowd_lod.has_method(&"schedule")
	var sched_crowd := _crowd(root, spots) if scheduled else []
	var sched_same := true
	var sched_diff := ""
	var frustum: Array = cam.get_frustum() if frustum_on else []
	var eye := cam.global_position
	var forward := -cam.global_basis.z
	var same := true
	var first_diff := ""
	for f in FRAMES:
		var delta := 0.004 + float(f % 5) * 0.004
		for p: FcPlayer in script_crowd:
			p.present_lod(delta, eye, forward, frustum)
		var codes := FcPlayer.classify_crowd(native_crowd, eye, forward, frustum)
		if codes.size() != BODIES:
			same = false
			first_diff = "classify returned %d codes" % codes.size()
			break
		for i in BODIES:
			(native_crowd[i] as FcPlayer).present_lod_coded(delta, codes[i], eye)
		if scheduled and sched_same:
			FcPlayer.classify_crowd(sched_crowd, eye, forward, frustum)
			if not FcPlayer.present_crowd(sched_crowd, delta, eye):
				sched_same = false
				sched_diff = "present_crowd fell back"
			else:
				var want := _presented_state(script_crowd)
				var got := _scheduled_state(sched_crowd)
				for i in BODIES:
					if want[i] != got[i] or (script_crowd[i] as FcPlayer).lod_held() != (sched_crowd[i] as FcPlayer).lod_held():
						sched_same = false
						sched_diff = "frame %d body %d at %s: script %s native %s" % [f, i, spots[i], want[i], got[i]]
						break
		var a := _state(script_crowd)
		var b := _state(native_crowd)
		if a != b:
			same = false
			for i in BODIES:
				if a[i] != b[i]:
					first_diff = "frame %d body %d at %s: script %s native %s" % [f, i, spots[i], a[i], b[i]]
					break
			break
	_check(same, "%d bodies x %d frames, %s: same counters as the script" % [BODIES, FRAMES, label], first_diff)
	if scheduled:
		_check(sched_same, "%d bodies x %d frames, %s: native thinning presents as the script" % [BODIES, FRAMES, label], sched_diff)
	else:
		_check(false, "the loaded gs-sim library has GSSimPresentLod.schedule")
	FcPlayer.forget_crowd()
	root.free()


func _run() -> void:
	if not GSSim.has(&"present"):
		_check(false, "the loaded gs-sim library has GSSimPresentLod")
		_report()
		return
	FcPlayer.classify_crowd([], Vector3.ZERO, Vector3.FORWARD, [])
	_parity(true, "frustum")
	_parity(false, "cone")
	var was := FcPlayer.occlusion_enabled
	FcPlayer.occlusion_enabled = false
	_parity(true, "frustum, occlusion off")
	FcPlayer.occlusion_enabled = was
	var crowd := FcPlayer.classify_crowd([], Vector3.ZERO, Vector3.FORWARD, [])
	_check(crowd.is_empty(), "no bodies: no codes")
	FcPlayer.present_native = false
	var lone := FcPlayer.new()
	var off := FcPlayer.classify_crowd([lone], Vector3.ZERO, Vector3.FORWARD, [])
	lone.free()
	_check(off.is_empty(), "cl_remote_lod_native 0: no codes, the script judges")
	FcPlayer.present_native = true
	FcPlayer.present_schedule_native = false
	var pair := _crowd(self, [Vector3(0, 0, 50), Vector3(0, 0, -50)])
	FcPlayer.classify_crowd(pair, Vector3.ZERO, Vector3.FORWARD, [])
	_check(not FcPlayer.present_crowd(pair, 0.016, Vector3.ZERO), "cl_remote_present_native 0: the bodies thin themselves")
	FcPlayer.present_schedule_native = true
	for p: FcPlayer in pair:
		p.free()
	_follow_parity()
	await _occlusion_parity()
	_quiet_tag_parity()
	_judged_tag_parity()
	FcPlayer.release_crowd()
	_report()


## follow_team_bodies: with the native list and with the script loop the same bodies end up judged for the same side, and the library
## must have `follow_changes` (so a box that loads an old library fails here rather than running the script twice).
class Spy:
	extends FcPlayer
	var asked := 0

	func follow_team_body() -> void:
		if _team_judged == Vector2i(team, FcTeamBodies.version):
			return
		asked += 1
		_team_judged = Vector2i(team, FcTeamBodies.version)


func _spies() -> Array:
	var out: Array = []
	for i in 40:
		var p := Spy.new()
		add_child(p)
		p.global_position = Vector3(i * 3.0, 0.0, 0.0)
		out.append(p)
	return out


func _follow_parity() -> void:
	var a := _spies()
	var b := _spies()
	var c := _spies()
	FcPlayer.classify_crowd(a, Vector3.ZERO, Vector3.FORWARD, [])
	var have: bool = FcPlayer._crowd_lod != null and FcPlayer._crowd_lod.has_method(&"follow_changes")
	_check(have, "the loaded gs-sim library has GSSimPresentLod.follow_changes (marker: native build in use)")
	var was := FcPlayer.follow_native
	var was_events := FcPlayer.follow_events
	var rng := RandomNumberGenerator.new()
	rng.seed = 41
	for round_at in 6:
		for i in 40:
			var t := rng.randi_range(0, 2)
			a[i].team = t
			b[i].team = t
			c[i].team = t
		FcTeamBodies.version += round_at % 2
		FcPlayer.follow_events = false
		FcPlayer.follow_native = true
		FcPlayer.follow_team_bodies(a)
		FcPlayer.follow_native = false
		FcPlayer.follow_team_bodies(b)
		FcPlayer.follow_events = true
		FcPlayer.follow_team_bodies(c)
		var settled := not FcPlayer.follow_dirty
		FcPlayer.follow_team_bodies(c)
		var same := true
		var same_events := settled
		for i in 40:
			same = same and a[i].asked == b[i].asked and a[i]._team_judged == b[i]._team_judged
			same_events = same_events and c[i].asked == b[i].asked and c[i]._team_judged == b[i]._team_judged
		_check(same, "follow round %d: native list judges the same bodies as the script loop" % round_at)
		_check(same_events, "follow round %d: the change-driven pass judges the same bodies and then rests" % round_at)
	FcPlayer.follow_native = was
	FcPlayer.follow_events = was_events
	for p: FcPlayer in a + b + c:
		p.free()


## Bodies behind and beside walls, judged by gs-sim's rays (`GSSimPresentLod.hidden_behind`) and by each body's own
## [method FcPlayer._behind_world]: the same ones hidden, some hidden and some not, the answer kept for the recheck time.
func _occlusion_parity() -> void:
	const MASK := 1 << 19
	var root := Node3D.new()
	add_child(root)
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	for i in 24:
		var wall := StaticBody3D.new()
		wall.collision_layer = MASK
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(6.0, rng.randf_range(1.0, 5.0), 6.0)
		shape.shape = box
		wall.add_child(shape)
		root.add_child(wall)
		var a := TAU * i / 24.0
		wall.global_position = Vector3(cos(a) * 25.0, box.size.y * 0.5, sin(a) * 25.0)
	var spots: Array = []
	for i in BODIES:
		var a := rng.randf() * TAU
		spots.append(Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(12.0, 60.0))
	var bodies := _crowd(root, spots)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var was_mask: int = FcPlayer.TagRules.occluder_mask
	FcPlayer.TagRules.occluder_mask = MASK
	var eye := Vector3(0.0, 1.7, 0.0)
	# Only a body inside a real frustum is marked for the occluder ray (the cone test casts none, in script or native).
	var camera := Camera3D.new()
	camera.fov = 100.0
	root.add_child(camera)
	camera.global_position = eye
	FcPlayer.classify_crowd(bodies, eye, Vector3.FORWARD, camera.get_frustum())
	var have: bool = FcPlayer._crowd_occludes
	_check(have, "the loaded gs-sim library has GSSimPresentLod.hidden_behind")
	if have:
		var candidates: PackedInt32Array = FcPlayer._crowd_lod.occlusion_candidates()
		var want := PackedInt32Array()
		for i in candidates:
			if bodies[i]._behind_world(eye):
				want.append(i)
		var space: PhysicsDirectSpaceState3D = root.get_world_3d().direct_space_state
		var got: PackedInt32Array = FcPlayer._crowd_lod.hidden_behind(space, eye, MASK, 1000, 100)
		_check(got == want, "gs-sim hides the bodies the script hides (%d of %d)" % [want.size(), candidates.size()], "script %s native %s" % [want, got])
		_check(want.size() > 0 and want.size() < candidates.size(), "the walls hide some of them and not others")
		_check(FcPlayer._crowd_lod.hidden_behind(space, eye, 0, 1099, 100) == want, "an answer is kept until the recheck")
		_check(FcPlayer._crowd_lod.hidden_behind(space, eye, 0, 1100, 100).is_empty(), "without a world mask nothing is hidden")
	FcPlayer.TagRules.occluder_mask = was_mask
	FcPlayer.forget_crowd()
	root.free()


## An enemy's hidden name tag left alone until gs-sim wakes it (`GSSimPresentLod.wake_tags`) shows what the tag worked out every frame shows,
## through a turning camera, moving bodies, a hover that ends, changed enemy modes and a changed side; and most tags are in fact left alone.
func _quiet_tag_parity() -> void:
	var Rules := FcPlayer.TagRules
	var was := [Rules.viewer_id, Rules.viewer_team, Rules.enemy_bar_mode, Rules.enemy_name_mode]
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3(0.0, 1.7, 0.0)
	cam.make_current()
	var rng := RandomNumberGenerator.new()
	rng.seed = 12
	var spots: Array = []
	for i in 60:
		var a := rng.randf() * TAU
		spots.append(Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(4.0, 50.0))
	var crowds := [_crowd(root, spots), _crowd(root, spots)]
	for bodies: Array in crowds:
		for i in bodies.size():
			var p: FcPlayer = bodies[i]
			p.player_id = 100 + i
			p.team = 1 + i % 2
			p.health = GSHealth.new()
			p.add_child(p.health)
			p.health.max_health = 100.0
			p.health.health = 100.0
			p.health.alive = true
	Rules.viewer_id = 1
	Rules.viewer_team = 1
	Rules.enemy_bar_mode = 0
	Rules.enemy_name_mode = 1
	var diff := ""
	var shown := 0
	var skipped := 0
	var watched := true
	for f in 400:
		cam.rotation.y = f * 0.05 if f < 250 else 250 * 0.05
		if f == 150:
			Rules.enemy_bar_mode = 1
		if f == 200:
			Rules.viewer_team = 2
		if f == 300:
			Rules.enemy_name_mode = 2
		if f == 330:
			Rules.enemy_name_mode = 1
		var step := Vector3(rng.randf_range(-0.2, 0.2), 0.0, rng.randf_range(-0.2, 0.2))
		for bodies: Array in crowds:
			for i in bodies.size():
				bodies[i].global_position += step if i % 3 == 0 else Vector3.ZERO
				if f == 270 and i == 5:
					bodies[i].team = 3 - bodies[i].team
		var quiet: Array = crowds[1]
		FcPlayer.classify_crowd(quiet, cam.global_position, -cam.global_basis.z, [])
		for p: FcPlayer in crowds[0]:
			p._present_health_tag(0.016)
		FcPlayer._tags_watched = quiet[0]._wake_tags(quiet)
		watched = watched and FcPlayer._tags_watched
		for p: FcPlayer in quiet:
			# The test FcPlayer.present makes before it works a tag out.
			if not FcPlayer._tags_watched or p._tag_quiet != FcPlayer._tag_epoch or p.team != p._tag_quiet_team:
				p._present_health_tag(0.016)
			else:
				skipped += 1
		FcPlayer._tags_watched = false
		for i in quiet.size():
			var a := _tag_look(crowds[0][i])
			shown += 1 if a[0] else 0
			if diff.is_empty() and a != _tag_look(quiet[i]):
				diff = "frame %d body %d: every frame %s, watched %s" % [f, i, a, _tag_look(quiet[i])]
	_check(watched, "the loaded gs-sim library has GSSimPresentLod.wake_tags")
	_check(diff.is_empty(), "quiet name tags show what tags worked out every frame show", diff)
	_check(shown > 0 and skipped > 400 * 60 / 4, "tags were shown (%d) and most enemies' left alone (%d of %d)" % [shown, skipped, 400 * 60])
	Rules.viewer_id = was[0]
	Rules.viewer_team = was[1]
	Rules.enemy_bar_mode = was[2]
	Rules.enemy_name_mode = was[3]
	FcPlayer.forget_crowd()
	root.free()


## A game script's own rule: the cursor is always on this body.
class AlwaysHovered:
	extends FcPlayer

	func _under_cursor(_camera_now: Camera3D) -> bool:
		return true


## Tags judged by gs-sim's GSSimTagJudge show, fade and hang as the script's own do, and a body whose script replaces a rule keeps that rule.
func _judged_tag_parity() -> void:
	var Rules := FcPlayer.TagRules
	var was := [Rules.viewer_id, Rules.viewer_team, Rules.enemy_bar_mode, Rules.enemy_name_mode]
	var was_native := FcPlayer.native_tag_judge
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3(0.0, 1.7, 0.0)
	cam.make_current()
	var rng := RandomNumberGenerator.new()
	rng.seed = 46
	var spots: Array = []
	for i in 40:
		var a := rng.randf() * TAU
		spots.append(Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(3.0, 70.0))
	var crowds := [_crowd(root, spots), _crowd(root, spots)]
	var own := AlwaysHovered.new()
	root.add_child(own)
	own.global_position = Vector3(0.0, 0.0, 8.0)
	for bodies: Array in crowds + [[own]]:
		for i in bodies.size():
			var p: FcPlayer = bodies[i]
			p.player_id = 300 + i
			p.team = 2 - i % 2
			p.health = GSHealth.new()
			p.add_child(p.health)
			p.health.max_health = 100.0
			p.health.health = 100.0
			p.health.alive = true
	Rules.viewer_id = 1
	Rules.viewer_team = 1
	Rules.enemy_bar_mode = 1
	Rules.enemy_name_mode = 1
	var diff := ""
	var shown := 0
	var judged := 0
	for f in 300:
		cam.rotation.y = f * 0.05
		if f == 200:
			Rules.enemy_bar_mode = 2
		for bodies: Array in crowds:
			for i in bodies.size():
				bodies[i].global_position.x += 0.05 if i % 3 == 0 else 0.0
				bodies[i].health.alive = i != 7 or f < 100
		FcPlayer.open_render_batch()
		for side in 2:
			FcPlayer.native_tag_judge = side == 1
			for p: FcPlayer in crowds[side]:
				judged += int(p._judged_native())
				p._present_health_tag(0.016)
		own._present_health_tag(0.016)
		for i in spots.size():
			var a := _judged_look(crowds[0][i])
			shown += int(a[0])
			if diff.is_empty() and a != _judged_look(crowds[1][i]):
				diff = "frame %d body %d: script %s, gs-sim %s" % [f, i, a, _judged_look(crowds[1][i])]
		FcPlayer.close_render_batch()
	var has := GSSim.has(&"tag_judge")
	_check(not has or judged == 300 * spots.size(), "gs-sim judged every tag of its crowd (tag_judge in the library: %s)" % has, str(judged))
	_check(diff.is_empty() and shown > 0, "gs-sim's tags show, fade and hang as the script's (%d shown)" % shown, diff)
	_check((not has or own._tag_own_rules == 1) and own._shown_drawn and own._shown_named, "a body whose script replaces _under_cursor keeps its rule with native on",
		"own rules %d, drawn %s" % [own._tag_own_rules, own._shown_drawn])
	FcPlayer.native_tag_judge = was_native
	Rules.viewer_id = was[0]
	Rules.viewer_team = was[1]
	Rules.enemy_bar_mode = was[2]
	Rules.enemy_name_mode = was[3]
	root.free()


## What the tag of [param p] was judged to show, and how faded, how large and where when it draws.
func _judged_look(p: FcPlayer) -> Array:
	if not p._shown_drawn:
		return [false]
	return [true, p._shown_bar, p._shown_named, snappedf(p._drawn_opacity, 0.0001), snappedf(p._tag_draw_scale, 0.0001), p._drawn_at.snappedf(0.001)]


## Whether a body's tag is drawn, its opacity and whether its bar is.
func _tag_look(p: FcPlayer) -> Array:
	var tag := p._health_tag
	if tag == null or not tag.visible:
		return [false]
	return [true, p._shown_bar, p._shown_named, snappedf(p._shown_opacity, 0.0001)]

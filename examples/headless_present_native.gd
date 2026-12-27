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
	_name_tags()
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


## A game script's own rule: the cursor is always on this body.
class AlwaysHovered:
	extends FcPlayer

	func _under_cursor(_camera_now: Camera3D) -> bool:
		return true


## gs-sim's name tags (GSSimNameTags) on a small crowd: who wears one, through a turning camera, a changed mode, a death, a fade with distance
## and a body whose script replaces a rule.
func _name_tags() -> void:
	if not _check(GSSim.has(&"name_tags"), "the loaded gs-sim library has GSSimNameTags"):
		return
	var Rules := FcPlayer.TagRules
	var was := [Rules.viewer_id, Rules.viewer_team, Rules.enemy_bar_mode, Rules.enemy_name_mode, Rules.client_names, Rules.client_bars, Rules.occluder_mask]
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3(0.0, 1.2, 0.0)
	cam.make_current()
	# An enemy ahead, a team-mate to the right, an enemy past the fade behind, and one whose script says the cursor is always on it.
	var bodies := _crowd(root, [Vector3(0, 0, -10), Vector3(10, 0, 0), Vector3(0, 0, Rules.fade_end + 5.0)])
	var own := AlwaysHovered.new()
	root.add_child(own)
	own.global_position = Vector3(-10.0, 0.0, 0.0)
	bodies.append(own)
	FcPlayer.make_name_tags()
	for i in bodies.size():
		var p: FcPlayer = bodies[i]
		p.player_id = 300 + i
		p.team = 1 if i == 1 else 2
		p.health = GSHealth.new()
		p.add_child(p.health)
		p.health.max_health = 100.0
		p.health.health = 100.0
		p.health.alive = true
		p.bind_name_tag()
	Rules.viewer_id = 1
	Rules.viewer_team = 1
	Rules.enemy_bar_mode = 0
	Rules.enemy_name_mode = 1
	Rules.client_names = Rules.ALL
	Rules.client_bars = Rules.ALL
	Rules.occluder_mask = 0
	_step_tags(cam, 1)
	_check(_tag_look(bodies[0]) == [true, false, true] and (bodies[0] as FcPlayer)._health_tag.visible, "the enemy under the crosshair wears a name alone", str(_tag_look(bodies[0])))
	_check(_tag_look(bodies[1]) == [true, true, true], "a team-mate wears both without it", str(_tag_look(bodies[1])))
	_check(own._tag_own_rules == 1 and _tag_look(own) == [true, false, true], "a body whose script replaces _under_cursor keeps its rule", str(_tag_look(own)))
	_check((bodies[0] as FcPlayer)._tag_own_rules == 0, "and a stock body has none of its own")
	cam.rotation.y = PI
	_step_tags(cam, 1)
	_check(_tag_look(bodies[0])[0], "a name found by the crosshair holds for a moment")
	_step_tags(cam, 60)
	_check(not _tag_look(bodies[0])[0] and not (bodies[0] as FcPlayer)._health_tag.visible, "and goes once the camera has turned away")
	Rules.enemy_name_mode = 2
	_step_tags(cam, 1)
	_check(_tag_look(bodies[0])[0] and not _tag_look(bodies[2])[0], "names always on show every enemy nearer than the fade", str(_tag_look(bodies[2])))
	(bodies[1] as FcPlayer).health.alive = false
	_step_tags(cam, 1)
	_check(not _tag_look(bodies[1])[0] and not (bodies[1] as FcPlayer)._health_tag.visible, "a dead body wears none")
	(bodies[0] as FcPlayer).clear_name_tag()
	_check(FcPlayer._names.state_of(bodies[0]).is_empty() and not (bodies[0] as FcPlayer)._health_tag.visible, "nor one the viewer looks through")
	Rules.viewer_id = was[0]
	Rules.viewer_team = was[1]
	Rules.enemy_bar_mode = was[2]
	Rules.enemy_name_mode = was[3]
	Rules.client_names = was[4]
	Rules.client_bars = was[5]
	Rules.occluder_mask = was[6]
	FcPlayer.tell_tag_rules()
	root.free()


func _step_tags(cam: Camera3D, frames: int) -> void:
	FcPlayer.tell_tag_rules()
	for _i in frames:
		FcPlayer.step_name_tags(cam, 0.016)


## Whether the tag of [param p] is drawn, its bar and its name.
func _tag_look(p: FcPlayer) -> Array:
	var state: PackedFloat64Array = FcPlayer._names.state_of(p)
	if state.is_empty() or state[0] <= 0.0:
		return [false, false, false]
	return [true, state[1] > 0.0, state[2] > 0.0]

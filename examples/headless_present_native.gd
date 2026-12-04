extends GSGameCheckSuite

const FcPlayer := preload("../game/fc_player.gd")

## The native present pass (one GSSimPresentLod call a frame) judges every remote body as FcPlayer.present_lod does: three seeded crowds,
## presented by the script, by the native codes and by the native thinning (FcPlayer.present_crowd), keep the same thinning counters and animation
## gates every frame. Skips without GSSimPresentLod (the third crowd without its schedule). Run: ./game.sh --no-parse test headless_present_native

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
		print("  SKIP: this gs-sim library has no GSSimPresentLod.schedule")
	FcPlayer.forget_crowd()
	root.free()


func _run() -> void:
	if not GSSim.has(&"present"):
		print("  SKIP: this gs-sim library has no GSSimPresentLod")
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
	FcPlayer.classify_crowd(a, Vector3.ZERO, Vector3.FORWARD, [])
	var have: bool = FcPlayer._crowd_lod != null and FcPlayer._crowd_lod.has_method(&"follow_changes")
	_check(have, "the loaded gs-sim library has GSSimPresentLod.follow_changes (marker: native build in use)")
	var was := FcPlayer.follow_native
	var rng := RandomNumberGenerator.new()
	rng.seed = 41
	for round_at in 6:
		for i in 40:
			var t := rng.randi_range(0, 2)
			a[i].team = t
			b[i].team = t
		FcTeamBodies.version += round_at % 2
		FcPlayer.follow_native = true
		FcPlayer.follow_team_bodies(a)
		FcPlayer.follow_native = false
		FcPlayer.follow_team_bodies(b)
		var same := true
		for i in 40:
			same = same and a[i].asked == b[i].asked and a[i]._team_judged == b[i]._team_judged
		_check(same, "follow round %d: native list judges the same bodies as the script loop" % round_at)
	FcPlayer.follow_native = was
	for p: FcPlayer in a + b:
		p.free()

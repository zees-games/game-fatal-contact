extends GSGameCheckSuite

const FcPlayer := preload("../game/fc_player.gd")
const FcKillcamBodies := preload("../game/fc_killcam_bodies.gd")

## Remote players nobody can see are presented less often, and the ones in view never are (arena-client-perf-1).
## A bare FcPlayer has no controller, so `present` returns at once and the counters in `present_lod` are the whole
## story. Run: [code]godot --headless --path . res://examples/headless_remote_lod.tscn[/code]

const SECTIONS := 14
const CHECKS := 71

var _entered := 0
var _completed := 0
var _root: Node3D = null
var _cam: Camera3D = null


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	print("game-fatal-contact: remote players out of sight are thinned, in sight are not")
	_run.call_deferred()


func _section(title: String) -> void:
	_entered += 1
	print("")
	print(title)


func _done() -> void:
	_completed += 1


func _body(at: Vector3) -> FcPlayer:
	var p := FcPlayer.new()
	_root.add_child(p)
	p.global_position = at
	return p


## A remote body with a figure, a held gun and a crest, as far as [method FcPlayer.present_lod] needs one.
func _armed_body(at: Vector3) -> FcPlayer:
	var p := _body(at)
	p.health = GSHealth.new()
	p.add_child(p.health)
	p.figure = GSHumanoidFigure.new()
	p.add_child(p.figure)
	p.held = AwWorldModel.new()
	p.add_child(p.held)
	var crest := Node3D.new()
	p.add_child(crest)
	p.set("_crest", crest)
	return p


func _shown(node: Variant) -> bool:
	return node is Node3D and (node as Node3D).visible


## Presents [param p] for [param frames] frames and returns how many of them were let through (lod counter reset).
func _passes(p: FcPlayer, frames: int) -> int:
	var passed := 0
	var frustum := _cam.get_frustum()
	for _i in frames:
		var before := p.get("_lod_frames") as int
		p.present_lod(0.016, _cam.global_position, -_cam.global_basis.z, frustum)
		if (p.get("_lod_frames") as int) == 0 or (p.get("_lod_frames") as int) <= before:
			passed += 1
	return passed


func _test_figure_draw_range() -> void:
	_section("past the figure's draw range its gun and crest go with it (arena-vm-regress-1)")
	# The figure's mesh stops drawing at its draw range (cl_figure_draw_range); a gun left on would float alone in the sky.
	var armed := _armed_body(Vector3(0, 0, -(GSHumanoidFigure.DRAW_RANGE - 20.0)))
	var _n := _passes(armed, 1)
	_check(armed.held.visible and _shown(armed.get("_crest")), "20 m inside the range: gun and crest drawn")
	armed.global_position = Vector3(0, 0, -(GSHumanoidFigure.DRAW_RANGE + 20.0))
	_n = _passes(armed, 1)
	_check(not armed.held.visible, "20 m past it: the gun is hidden")
	_check(armed.get("_crest") != null and not _shown(armed.get("_crest")), "20 m past it: the crest is hidden")
	armed.held.hide_while_switching = true
	armed.call(&"_present_held", true)
	_check(not armed.held.visible, "its present keeps the gun hidden (the model's own switch hook shows it otherwise)")
	armed.global_position = Vector3(0, 0, -(GSHumanoidFigure.DRAW_RANGE - 20.0))
	_n = _passes(armed, 1)
	_check(armed.held.visible and _shown(armed.get("_crest")), "back in range: both drawn again")
	FcPlayer.figure_draw_range = 0.0
	armed.global_position = Vector3(0, 0, -(GSHumanoidFigure.DRAW_RANGE + 20.0))
	_n = _passes(armed, 1)
	_check(armed.held.visible and _shown(armed.get("_crest")), "cl_figure_draw_range 0: drawn at every distance, gun and crest too")
	FcPlayer.figure_draw_range = GSHumanoidFigure.DRAW_RANGE
	_done()

	_section("a figure whose skin is hidden draws no gun either (floatgun-ak-1)")
	# A camera fade or a death hides the skin; the gun at its hand would hang in the air alone (the owner's AK).
	armed.figure.build(null)
	var skin: MeshInstance3D = armed.figure.mesh()
	_check(skin != null, "the built figure has a skin")
	if skin != null:
		skin.visible = false
		armed.call(&"_present_held", true)
		_check(not armed.held.visible, "skin hidden: the gun is hidden")
		skin.visible = true
		armed.call(&"_present_held", true)
		_check(armed.held.visible, "skin drawn again: the gun is back")
	else:
		_check(false, "skin hidden: the gun is hidden", "no skin")
		_check(false, "skin drawn again: the gun is back", "no skin")
	_done()


func _run() -> void:
	_root = Node3D.new()
	add_child(_root)
	_cam = Camera3D.new()
	_cam.fov = 75.0
	_root.add_child(_cam)
	_cam.global_position = Vector3.ZERO
	_cam.look_at(Vector3(0, 0, -10), Vector3.UP)
	_cam.make_current()
	await get_tree().process_frame
	FcPlayer.present_lod_enabled = true
	FcPlayer.lod_frustum = true
	FcPlayer.lod_off_every = 4

	_section("a body in the frustum is presented every frame")
	var ahead := _body(Vector3(0, 0, -20))
	_check(_passes(ahead, 8) == 8, "20 m straight ahead: all 8 frames", "%d" % _passes(ahead, 8))
	var edge := _body(Vector3(12, 0, -20))
	_check(_passes(edge, 8) == 8, "inside the right edge of the view: all 8 frames", "%d" % _passes(edge, 8))
	var near := _body(Vector3(0, 0, 4))
	_check(_passes(near, 8) == 8, "behind but within 6 m: all 8 frames")
	_done()

	_section("a body out of the frustum is presented every fourth frame")
	var behind := _body(Vector3(0, 0, 20))
	_check(_passes(behind, 8) == 2, "20 m behind: 2 of 8 frames", "%d" % _passes(behind, 8))
	var beside := _body(Vector3(40, 0, -20))
	_check(_passes(beside, 8) == 2, "past the right edge of the view (the old cone kept it): 2 of 8", "%d" % _passes(beside, 8))
	var carried := _body(Vector3(0, 0, 20))
	var _a := _passes(carried, 3)
	_check((carried.get("_lod_delta") as float) > 0.04, "the skipped time is carried to the frame that presents")
	_done()

	_test_cvars()

	_test_figure_draw_range()

	_test_dead_joiner()

	await _test_thinned_switch()
	await _test_thinned_launchers()
	await _test_thinned_magazines()

	_section("the kill-cam recording cap")
	_check(FcKillcamBodies.record_hz == 30.0, "default 30 recordings a second")
	_check(FcKillcamBodies.record_hz > 0.0 and 1.0e6 / FcKillcamBodies.record_hz < 40000.0, "a gap under 40 ms: the replay interpolates between rows")
	_check(FcKillcamBodies.crowd_players == 24 and FcKillcamBodies.hz_for(24) == FcKillcamBodies.record_hz, "24 players (cl_killcam_crowd 24): cl_killcam_hz")
	_check(FcKillcamBodies.hz_for(64) == FcKillcamBodies.crowd_hz and FcKillcamBodies.crowd_hz == 15.0, "64 players: cl_killcam_crowd_hz, 15")
	_check(FcKillcamBodies.hz_for(32) == FcKillcamBodies.crowd_hz, "32 players, a 16v16: the crowd rate")
	var crowd := FcKillcamBodies.crowd_players
	FcKillcamBodies.crowd_players = 0
	_check(FcKillcamBodies.hz_for(64) == FcKillcamBodies.record_hz, "cl_killcam_crowd 0: never the crowd rate")
	FcKillcamBodies.crowd_players = crowd
	_done()

	_test_lod_crowd()

	_test_anim_gate()
	_root.queue_free()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## A body built while its player is dead draws no gun until it is alive and out of the death pose.
## A thinned body's gun is stopped, and only its own frame builds a model put off by the frame's build budget.
func _test_thinned_switch() -> void:
	_section("a thinned body that changes weapon still gets its gun")
	var budget := AwWorldModel.equip_budget_usec
	AwWorldModel.equip_budget_usec = 1
	var body := _armed_body(Vector3(0, 0, -30))
	var other := _armed_body(Vector3(2, 0, -30))
	body.mirrored = true
	await get_tree().process_frame
	body.call(&"_set_held_lod", true)
	_check(not body.held.is_ticking(), "thinned with nothing to build: the gun is stopped")
	# Another body's gun spends this frame's budget first.
	var _first: GSResult = other.held.equip(AwWeaponArtTable.table().get(&"smg") as AwWeaponVisual)
	body.mirror_weapon = &"rifle"
	body.call(&"_present_held", false)
	_check(body.held.equipped() == &"rifle" and not body.held.describe()["has_model"], "over the budget: the build is put off")
	for _i in 10:
		await get_tree().process_frame
	_check(body.held.describe()["has_model"], "built within ten frames, still thinned")
	body.call(&"_present_held", false)
	_check(not body.held.is_ticking(), "built: the gun is stopped again")
	AwWorldModel.equip_budget_usec = budget
	_done()


## A thinned gun runs no frames, but a launcher's reload is one a watcher sees from afar: the gun dips, the round is in the hand.
func _test_thinned_launchers() -> void:
	_section("a thinned body's launcher reload still plays, then its gun stops again")
	for id: StringName in [&"launcher", &"grenade_launcher", &"quad_launcher"]:
		var body := _armed_body(Vector3(0, 0, -36))
		body.mirrored = true
		body.mirror_weapon = id
		body.set(&"_held_hooks", FcPlayer.HELD_RELOADING)  # _hold_weapon's, which a bare body never ran
		body.call(&"_present_held", false)
		await _until(func() -> bool: return body.held.describe()["has_model"], 2.0)
		body.call(&"_set_held_lod", true)
		_check(not body.held.is_ticking(), "%s, thinned with nothing to do: the gun is stopped" % id)
		body.mirror_reloading = true
		body.call(&"_present_held", false)
		var round_shown := func() -> bool:
			return body.held.get(&"_reload_blend") as float >= 1.0 and _shown(body.held.get(&"_round"))
		_check(await _until(round_shown, 4.0), "%s: the gun dips and its round is shown" % id,
			"reload blend %.2f" % (body.held.get(&"_reload_blend") as float))
		body.mirror_reloading = false
		body.call(&"_present_held", false)
		var stopped := func() -> bool:
			return not body.held.is_ticking() and body.held.get(&"_reload_blend") as float <= 0.0 and not _shown(body.held.get(&"_round"))
		_check(await _until(stopped, 2.0), "%s: back at the carry, the gun is stopped again" % id,
			"reload blend %.2f, ticking %s" % [body.held.get(&"_reload_blend") as float, body.held.is_ticking()])
		body.queue_free()
	_done()


## Waits for [param met] for at most [param seconds]; whether it came.
## A magazine gun stopped with its reload under way froze with the magazine out in mid-air: told while thinned, or thinned mid-reload.
func _test_thinned_magazines() -> void:
	_section("a thinned body's magazine reload finishes, its magazine seated")
	for id: StringName in [&"rifle", &"smg"]:
		var body := _armed_body(Vector3(0, 0, -36))
		body.mirrored = true
		body.mirror_weapon = id
		body.set(&"_held_hooks", FcPlayer.HELD_RELOADING)  # _hold_weapon's, which a bare body never ran
		body.call(&"_present_held", false)
		await _until(func() -> bool: return body.held.describe()["has_model"], 2.0)
		body.call(&"_set_held_lod", true)
		_check(not body.held.is_ticking(), "%s, thinned with nothing to do: the gun is stopped" % id)
		var dipped := func() -> bool: return body.held.get(&"_reload_blend") as float >= 1.0 and body.held.get(&"_mag") != null
		var seated := func() -> bool:
			return not body.held.is_ticking() and body.held.get(&"_reload_blend") as float <= 0.0 and body.held.get(&"_mag") == null
		var state := func() -> String:
			return "reload blend %.2f, magazine out %s, ticking %s" % [
				body.held.get(&"_reload_blend") as float, body.held.get(&"_mag") != null, body.held.is_ticking()]
		for mid_reload: bool in [false, true]:
			var how := "thinned mid-reload" if mid_reload else "told to reload while thinned"
			body.call(&"_set_held_lod", not mid_reload)
			body.mirror_reloading = true
			body.call(&"_present_held", false)
			if mid_reload:
				await _until(func() -> bool: return body.held.get(&"_mag") != null, 4.0)
				body.call(&"_set_held_lod", true)
			_check(await _until(dipped, 4.0), "%s, %s: the gun dips and its magazine leaves" % [id, how], state.call())
			body.mirror_reloading = false
			body.call(&"_present_held", false)
			_check(await _until(seated, 3.0), "%s, %s: the magazine is seated and the gun stopped again" % [id, how], state.call())
		body.queue_free()
	_done()


func _until(met: Callable, seconds: float) -> bool:
	var ends := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not (met.call() as bool):
		if Time.get_ticks_msec() > ends:
			return false
		await get_tree().process_frame
	return true


func _test_dead_joiner() -> void:
	_section("a body built while its player is dead draws no gun (floatgun-ak-1)")
	# A joiner builds every body at once; one whose player was dead hung its gun at the hand's rest until a present reached it.
	var joined := _body(Vector3(0, 0, -10))
	joined.health = GSHealth.new()
	joined.add_child(joined.health)
	joined.health.alive = false
	joined.attach_body_mesh(Color.WHITE)
	_check(joined.held != null, "the built body holds a gun model")
	_check(joined.held == null or not joined.held.visible, "built hidden: nothing drawn before a present")
	joined.call(&"_mend_body")
	_check(joined.held == null or not joined.held.visible, "dead: mending the body does not show the gun")
	joined.health.alive = true
	joined.call(&"_present_held", true)
	_check(joined.held != null and joined.held.visible, "alive and presented: the gun is drawn")
	joined.figure.state = GSPlayerAnimState.DEAD
	joined.call(&"_present_held", true)
	_check(joined.held != null and not joined.held.visible, "alive but still in the death pose: the gun is hidden")
	_done()


## The cl_remote_lod cvars: the rate, off, and the cone instead of the frustum.
func _test_cvars() -> void:
	_section("the cvars")
	FcPlayer.lod_off_every = 8
	var slow := _body(Vector3(0, 0, 20))
	_check(_passes(slow, 16) == 2, "cl_remote_lod_every 8: 2 of 16 frames", "%d" % _passes(slow, 16))
	FcPlayer.lod_off_every = 1
	var every := _body(Vector3(0, 0, 20))
	_check(_passes(every, 8) == 8, "cl_remote_lod_every 1 presents everything")
	FcPlayer.lod_off_every = 4
	FcPlayer.present_lod_enabled = false
	var off := _body(Vector3(0, 0, 20))
	_check(_passes(off, 8) == 8, "cl_remote_lod 0 presents everything")
	FcPlayer.present_lod_enabled = true
	FcPlayer.lod_frustum = false
	var cone := _body(Vector3(40, 0, -20))
	_check(_passes(cone, 8) == 8, "cl_remote_lod_frustum 0: the cone keeps that body in view (all 8)", "%d" % _passes(cone, 8))
	var cone_back := _body(Vector3(0, 0, 20))
	_check(_passes(cone_back, 8) == 2, "cl_remote_lod_frustum 0: behind is still thinned")
	FcPlayer.lod_frustum = true
	_done()


## Above cl_remote_lod_crowd players the anim-gate and far-tier distances shrink by cl_remote_lod_crowd_scale.
func _test_lod_crowd() -> void:
	_section("a crowd thins nearer bodies (fc-64p-2)")
	_check(FcPlayer.lod_distance_scale(24) == FcPlayer.lod_scale, "24 players (cl_remote_lod_crowd 24): the distances as set")
	_check(is_equal_approx(FcPlayer.lod_distance_scale(32), FcPlayer.lod_scale * FcPlayer.lod_crowd_scale), "32 players, a 16v16: times the crowd scale")
	_check(is_equal_approx(FcPlayer.lod_distance_scale(64), FcPlayer.lod_scale * FcPlayer.lod_crowd_scale), "64 players: times the crowd scale")
	FcPlayer.anim_gate_enabled = true
	FcPlayer.set_lod_crowd(64)
	var mid := _body(Vector3(0, 0, -16))
	var _m := _passes(mid, 1)
	_check(is_equal_approx(mid.get("_anim_min_dt") as float, FcPlayer.ANIM_GATE_FAR_DT), "64 players, 16 m in view: 30 Hz (past 20 x 0.67 m)")
	FcPlayer.set_lod_crowd(8)
	var _n := _passes(mid, 1)
	_check(is_equal_approx(mid.get("_anim_min_dt") as float, FcPlayer.ANIM_GATE_DT), "8 players, the same body: 60 Hz")
	_done()


func _test_anim_gate() -> void:
	_section("thinning is a rate, not only a frame count")
	FcPlayer.anim_gate_enabled = true
	var fast_behind := _body(Vector3(0, 0, 20))
	var fast_n := 0
	var fast_frustum := _cam.get_frustum()
	for _i in 36:  # 36 frames of 4 ms (250 fps): a frame count of 4 alone would be 9 presents; 30 Hz makes it 4
		var b4 := fast_behind.get("_lod_frames") as int
		fast_behind.present_lod(0.004, _cam.global_position, -_cam.global_basis.z, fast_frustum)
		if (fast_behind.get("_lod_frames") as int) <= b4:
			fast_n += 1
	_check(fast_n >= 3 and fast_n <= 5, "out of sight at 250 fps: about 30 presents a second (4 of 36 frames)", "%d" % fast_n)
	FcPlayer.anim_gate_enabled = false
	var ungated := _body(Vector3(0, 0, 20))
	var ungated_n := 0
	for _i in 36:
		var b5 := ungated.get("_lod_frames") as int
		ungated.present_lod(0.004, _cam.global_position, -_cam.global_basis.z, fast_frustum)
		if (ungated.get("_lod_frames") as int) <= b5:
			ungated_n += 1
	_check(ungated_n == 9, "cl_remote_anim_gate 0: back to every fourth frame (9 of 36)", "%d" % ungated_n)
	FcPlayer.anim_gate_enabled = true
	var mid := _body(Vector3(0, 0, -12))
	var _m := _passes(mid, 1)
	_check(is_equal_approx(mid.get("_anim_min_dt") as float, FcPlayer.ANIM_GATE_DT), "in view past 8 m: the clip is stepped at 60 Hz at most")
	var far := _body(Vector3(0, 0, -30))
	var _f := _passes(far, 1)
	_check(is_equal_approx(far.get("_anim_min_dt") as float, FcPlayer.ANIM_GATE_FAR_DT), "in view past 20 m: the clip is stepped at 30 Hz at most")
	var behind := _body(Vector3(0, 0, 20))
	var _b := _passes(behind, 8)
	_check(is_equal_approx(behind.get("_anim_min_dt") as float, FcPlayer.ANIM_GATE_OFF_DT), "out of sight: the clip is stepped at 10 Hz at most")
	var close := _body(Vector3(0, 0, -5))
	var _c := _passes(close, 1)
	_check((close.get("_anim_min_dt") as float) == 0.0, "in view within 8 m: the clip is stepped every frame")
	_done()

	_section("in a browser a gated body steps its clip every second present (web-frame-1)")
	var drawn := GSFpsState.new()
	var still_hz := FcPlayer.still_anim_hz
	FcPlayer.still_anim_hz = 0.0
	for every: int in [2, 1]:
		FcPlayer.anim_gate_every = every
		var gated := _armed_body(Vector3(0, 0, -12))
		gated.set("_anim_min_dt", FcPlayer.ANIM_GATE_DT)
		var stepped := 0
		for _i in 8:  # 8 frames of 70 ms (a 14 fps browser): the time gate alone lets every one through
			gated._present_rest(0.07, drawn)
			if (gated.get("_anim_owed") as float) == 0.0:
				stepped += 1
		_check(stepped == 8 / every, "anim_gate_every %d at 14 fps: the clip steps %d of 8 presents" % [every, 8 / every], "%d" % stepped)
	FcPlayer.anim_gate_every = 1
	FcPlayer.still_anim_hz = still_hz
	_done()

	_test_still_gate()


## A body standing still past 8 m steps its idle at cl_remote_still_anim_hz; a move wakes it the same present.
func _test_still_gate() -> void:
	_section("a body standing still steps its idle less often (figure-still-pose-skip-1)")
	var still_hz := FcPlayer.still_anim_hz
	FcPlayer.still_anim_hz = 10.0
	var drawn := GSFpsState.new()
	var idle := _armed_body(Vector3(0, 0, -12))
	idle.set("_anim_min_dt", FcPlayer.ANIM_GATE_DT)
	var steps := func(p: FcPlayer, frames: int, state: GSFpsState) -> int:
		var n := 0
		for _i in frames:
			p._present_rest(0.01, state)
			if (p.get("_anim_owed") as float) == 0.0:
				n += 1
		return n
	var _settle: int = steps.call(idle, 50, drawn)  # past STILL_AFTER_SEC
	var idle_n: int = steps.call(idle, 100, drawn)  # one second at 100 fps
	_check(idle_n >= 9 and idle_n <= 11, "still for a second at 100 fps: about 10 steps, not 50", "%d" % idle_n)
	var moving := GSFpsState.new()
	moving.velocity = Vector3(3.0, 0.0, 0.0)
	var woke: int = steps.call(idle, 4, moving)
	_check(woke >= 1, "a move steps the clip within one 60 Hz period (the owed time carried)", "%d" % woke)
	var moving_n: int = steps.call(idle, 100, moving)
	_check(moving_n >= 48 and moving_n <= 62, "moving: back to the 60 Hz gate (every 2nd frame at 100 fps)", "%d" % moving_n)
	FcPlayer.still_anim_hz = 0.0
	var off := _armed_body(Vector3(0, 0, -12))
	off.set("_anim_min_dt", FcPlayer.ANIM_GATE_DT)
	var _s: int = steps.call(off, 50, drawn)
	var off_n: int = steps.call(off, 100, drawn)
	_check(off_n >= 48 and off_n <= 62, "cl_remote_still_anim_hz 0: a still body keeps the 60 Hz gate", "%d" % off_n)
	FcPlayer.still_anim_hz = still_hz
	_done()

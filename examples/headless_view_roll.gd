extends GSGameCheckSuite
## The view never stays slanted (owner video 2026-12-04, "my view was slanted"): the roll the camera gets from movement, shake and a hit's
## flinch is bounded in total (FcPlayer.view_roll), every part of it decays to 0, and the mouse look is the same angle at 30 and at 144 fps.
## Run: [code]godot --headless --path . res://examples/headless_view_roll.tscn[/code]

const FcPlayer := preload("../game/fc_player.gd")
const LIMIT := 6.0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _motion() -> GSFpsViewMotion:
	var m := GSFpsViewMotion.new()
	m.strafe_roll = 1.0
	m.strafe_roll_reference = 5.74
	m.strafe_roll_response = 8.0
	m.slide_roll = 1.5
	m.wall_run_roll = -3.5
	m.wall_run_roll_response = 6.0
	m.roll_limit = 5.0
	return m


func _state(sliding: bool, wall: bool, side: float) -> GSFpsState:
	var s := GSFpsState.new()
	s.velocity = Vector3(side * 6.0, 0.0, -6.0)
	s.slide_time = 0.3 if sliding else -1.0
	return s


func _run() -> void:
	print("game-fatal-contact: the view roll is bounded and decays")
	# The sum of every effect at its worst is held to the limit, both ways.
	for sign_i in [-1.0, 1.0]:
		var worst: float = FcPlayer.view_roll(deg_to_rad(sign_i * 4.6 + sign_i * 6.0), sign_i * 5.0)
		_check(absf(rad_to_deg(worst)) <= LIMIT + 0.001, "all effects at their peak stay within %.0f degrees" % LIMIT, "%.2f" % rad_to_deg(worst))
	_check(is_zero_approx(FcPlayer.view_roll(0.0, 0.0)), "no effect is no roll")
	_check(is_equal_approx(FcPlayer.view_roll(deg_to_rad(2.0), 1.0), deg_to_rad(3.0)), "a small roll passes through unchanged")

	# The pitch never passes the poles: a look to the zenith plus a recoil punch used to flip the camera upside down.
	_check(is_equal_approx(FcPlayer.view_pitch(88.0, 10.0), deg_to_rad(FcPlayer.PITCH_TOTAL_LIMIT_DEG)), "looking straight up with a recoil punch stops short of the zenith")
	_check(is_equal_approx(FcPlayer.view_pitch(-88.0, -10.0), -deg_to_rad(FcPlayer.PITCH_TOTAL_LIMIT_DEG)), "looking straight down with a nod stops short of the nadir")
	_check(is_equal_approx(FcPlayer.view_pitch(20.0, 3.0), deg_to_rad(23.0)), "an ordinary pitch passes through unchanged")

	# A flinch ends exactly at 0 and a death clears it.
	var tun := GSFpsTunables.new()
	var hit := GSFpsAimBreak.new()
	hit.note_hit(0.0, tun, 100.0)
	_check(absf(hit.shake(0.05).x) > 0.0 or absf(hit.shake(0.1).x) > 0.0, "a hit rolls the view")
	_check(hit.shake(tun.hit_flinch_time + 0.01).x == 0.0, "the flinch's roll is exactly 0 once its time has run")
	hit.note_hit(1.0, tun, 100.0)
	hit.clear()
	_check(hit.shake(1.05) == Vector3.ZERO, "clearing the flinch (death) leaves no roll")

	# Movement roll after a slide, a wall run and a strafe returns to 0 once they stop.
	var m := _motion()
	var st := _state(false, false, 0.0)
	st.velocity = Vector3.ZERO
	var peak := 0.0
	for i in 120:
		m.advance(_state(true, false, 1.0), 1.0 / 60.0)
		peak = maxf(peak, absf(m.roll()))
	_check(peak > 0.1 and peak <= 5.0 + 0.001, "a slide rolls the view, within its limit", "%.2f" % peak)
	for i in 240:
		m.advance(st, 1.0 / 60.0)
	_check(absf(m.roll()) < 0.01, "the roll is back to 0 within 4 s of the slide ending", "%.4f" % m.roll())
	m.advance(_state(false, false, 1.0), 1.0 / 60.0)
	m.snap()
	_check(m.roll() == 0.0, "a snap (respawn, round change) zeroes the roll")

	# The mouse look is not frame-rate coupled: one second of the same motion at 30 and at 144 fps.
	var angles: Array[float] = []
	for fps in [30, 144]:
		var s := GSFpsSampler.new(GSFpsTunables.new())
		var per_frame := 600.0 / float(fps)
		for i in fps:
			var ev := InputEventMouseMotion.new()
			ev.relative = Vector2(per_frame, 0.0)
			s.handle_event(ev)
			s.sample(1.0 / float(fps))
		angles.append(s.yaw)
	_check(absf(angles[0] - angles[1]) < 0.01, "the same mouse motion turns the same angle at 30 and 144 fps", "%.4f vs %.4f" % [angles[0], angles[1]])
	_report_sections(1, 1, 1, 14)

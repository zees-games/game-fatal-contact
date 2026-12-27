extends GSGameCheckSuite

## Fatal Contact's slide needs sprint: crouch at a sprint slides, at a plain run or a walk it does not. And the
## aim on the movement command slows a player to sv_ads_speed_mult of the run.

const FcPlayer := preload("../game/fc_player.gd")
const FcModuleCvars := preload("../game/fc_module_cvars.gd")
const STEP := 1.0 / 30.0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _command(forward: float, buttons: int) -> GSFpsCommand:
	var c := GSFpsCommand.new()
	c.move = Vector2(0.0, forward)
	c.buttons = buttons
	return c


func _run_for(motor: GSFpsMotor, buttons: int, seconds: float) -> GSFpsState:
	var s := GSFpsState.new()
	s.mode = GSFpsState.Mode.GROUND

	for _i in range(int(seconds / STEP)):
		motor.simulate(s, _command(1.0, buttons), STEP)

	return s


func _run() -> void:
	print("arena: slide rules")
	var t := FcPlayer.fc_tunables()
	_check(t.slide_enabled, "sliding is on")
	_check(t.slide_requires_sprint, "a slide needs the sprint button")
	_check(is_equal_approx(t.slide_min_speed, 4.1), "the minimum speed is still 4.1 m/s")
	var motor := GSFpsMotor.new(t, GSFpsFlatBody.with_floor(0.0))

	var run := _run_for(motor, GSFpsCommand.BUTTON_SPRINT, 3.0)
	motor.simulate(run, _command(1.0, GSFpsCommand.BUTTON_SPRINT | GSFpsCommand.BUTTON_CROUCH), STEP)
	_check(run.is_sliding(), "crouch at a sprint slides")

	var jog := _run_for(motor, 0, 3.0)
	motor.simulate(jog, _command(1.0, GSFpsCommand.BUTTON_CROUCH), STEP)
	_check(not jog.is_sliding(), "crouch at a plain run does not slide")

	var walk := _run_for(motor, GSFpsCommand.BUTTON_WALK, 3.0)
	motor.simulate(walk, _command(1.0, GSFpsCommand.BUTTON_WALK | GSFpsCommand.BUTTON_CROUCH), STEP)
	_check(not walk.is_sliding(), "crouch at a walk does not slide")

	var hip := _run_for(motor, 0, 2.0).velocity.length()
	var aimed := _run_for(motor, FcPlayer.MOVE_BUTTON_AIM, 2.0).velocity.length()
	_check(hip > 0.0 and absf(aimed / hip - t.aim_speed_scale) < 0.02 and absf(aimed - 2.583) < 0.05,
		"aimed, a player moves at 2.58 m/s (%.2f of a %.2f run)" % [aimed, hip])
	_check(FcModuleCvars.MOVEMENT_CVARS.get("sv_ads_speed_mult", [""])[0] == "aim_speed_scale" \
		and FcPlayer.MOVEMENT_RULES.has("aim_speed_scale"), "sv_ads_speed_mult sets the rule, and it travels in RULES")
	t.aim_speed_scale = 1.0
	var unslowed := _run_for(GSFpsMotor.new(t, GSFpsFlatBody.with_floor(0.0)), FcPlayer.MOVE_BUTTON_AIM, 2.0).velocity.length()
	_check(is_equal_approx(unslowed, hip), "sv_ads_speed_mult 1 aims at full speed")
	_report()
	get_tree().quit(0 if _failed == 0 else 1)

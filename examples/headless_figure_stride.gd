extends RefCounted

## A remote body strides by the ground it covers, not by the velocity it replicates. The FC judge (fc-avatar-footage-parts-1) saw a bot pushing into
## the stair block on dm_atrium run on the spot (moonwalk) and lean its head and gun into the wall: the mover kept a run velocity while the drawn body
## stood still. Checked on [method FcPlayer._stride_velocity], the rule `GSSimRemoteRender.stride_anim` repeats and the parity check compares it with.

const FcPlayer := preload("../game/fc_player.gd")

const RUN := 5.7
const DT := 1.0 / 60.0
const FRAMES := 30

var suite: GSGameCheckSuite


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run(_target: FcPlayer) -> void:
	# A body out of the tree: the suite's own player presents every frame and would take the frame's stride first.
	var body := FcPlayer.new()
	var s := GSFpsState.new()
	s.mode = GSFpsState.Mode.GROUND
	s.velocity = Vector3(RUN, 0.0, 0.0)
	s.position = Vector3(3.0, 0.0, 3.0)
	# Running free: the drawn body covers v * dt a frame.
	var free := _drive(body, s, RUN * DT)
	suite._check(absf(free - RUN) < 0.05, "stride: a free run strides at its speed", "%.3f m/s (want %.1f)" % [free, RUN])
	# Blocked: the same velocity, the drawn body held at the block.
	var blocked := _drive(body, s, 0.0)
	suite._check(blocked == 0.0, "stride: a body pushing into a wall stands (no moonwalk, no stride frozen mid-step)", "%.3f m/s after %d frames" % [blocked, FRAMES])
	# Sliding along the wall at a third of the speed it asks for.
	var along := _drive(body, s, RUN * DT / 3.0)
	suite._check(absf(along - RUN / 3.0) < 0.1, "stride: a body sliding along a wall strides at the ground it covers", "%.3f m/s (want %.2f)" % [along, RUN / 3.0])
	# One held frame (snapshot timing) costs a free run little; a respawn jump never raises the speed.
	var _back := _drive(body, s, RUN * DT)
	var held := _drive(body, s, 0.0, 1)
	suite._check(held > 0.8 * RUN, "stride: one held frame does not drop the stride", "%.3f m/s" % held)
	s.position.x += 40.0
	var jumped := _drive(body, s, 0.0, 1)
	suite._check(absf(jumped - RUN) < 0.01, "stride: a teleport keeps the drawn speed", "%.3f m/s" % jumped)
	print("  stride: free %.2f, blocked %.2f, along %.2f, held frame %.2f, teleport %.2f m/s" % [free, blocked, along, held, jumped])
	body.free()


## [param frames] rendered frames of the drawn body moving [param step] metres along x; the stride speed of the last.
func _drive(body: FcPlayer, s: GSFpsState, step: float, frames := FRAMES) -> float:
	var out := Vector3.ZERO
	for i in frames:
		s.position.x += step
		body._stride_frame = -1  # a new rendered frame each step
		out = body._stride_velocity(s, DT)
	return Vector2(out.x, out.z).length()


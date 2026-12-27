extends GSAudioManager

## Fatal Contact's sound manager: gs-audio's, with the time it takes to start a sound and to drop the finished ones
## charged to `arena.audio`, so a recording says what sound costs on the game's thread. The mix itself runs on
## the engine's audio thread and is not in it; the report's `context.audio` names the driver and its latency.

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcTickBudget := preload("fc_tick_budget.gd")

## While the solo game is behind wall-clock time (FcTickBudget.shed_now), positional one-shots further than [constant SHED_NEAR] from the listener are limited to [constant SHED_FAR_PER_FRAME] a drawn frame;
## the rest are refused the way gs-audio refuses a sound over its concurrency limit (handle 0, `played` with `shed`). GameSpice Sim's sound desk does it, so no script runs per sound.
const SHED_NEAR := 12.0
const SHED_FAR_PER_FRAME := 2


func _init() -> void:
	shed_near = SHED_NEAR


## A sound without a position. Sim's desk times its own starts ([method follow_shed]); without the library it is timed here.
func play(id: StringName, volume_scale: float = 1.0, pitch_scale: float = 1.0) -> int:
	var t := Time.get_ticks_usec()
	var handle := super(id, volume_scale, pitch_scale)
	if desk == null:
		FcFrameProbe.add(&"audio", t)
	return handle


func _process(delta: float) -> void:
	var t := Time.get_ticks_usec()
	super(delta)
	FcFrameProbe.add(&"audio", t - follow_shed())


# native-twin: GSSimAudioDesk.take_spent_usec
## Tells the desk whether the game is behind, and returns what the frame's starts cost by its clock: charged as if they had begun that much earlier.
func follow_shed() -> int:
	shed_far_per_frame = SHED_FAR_PER_FRAME if FcTickBudget.shed_now >= FcTickBudget.SHED_ON else 0
	return desk.call(&"take_spent_usec") if desk != null else 0  # perf-lint: allow dynamic_call the optional library has no script type

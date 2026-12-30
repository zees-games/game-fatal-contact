extends GSAudioManager

## Fatal Contact's sound manager: gs-audio's, with the time it takes to start a sound and to drop the finished ones
## charged to `arena.audio`, so a recording says what sound costs on the game's thread. The mix itself runs on
## the engine's audio thread and is not in it; the report's `context.audio` names the driver and its latency.

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcSideLoops := preload("fc_side_loops.gd")
const FcTickBudget := preload("fc_tick_budget.gd")

## While the solo game is behind wall-clock time (FcTickBudget.shed_now), positional one-shots further than [constant SHED_NEAR] from the listener are limited to [constant SHED_FAR_PER_FRAME] a drawn frame;
## the rest are refused the way gs-audio refuses a sound over its concurrency limit (handle 0, `played` with `shed`). GameSpice Sim's sound desk does it, so no script runs per sound.
const SHED_NEAR := 12.0
const SHED_FAR_PER_FRAME := 2


func _init() -> void:
	shed_near = SHED_NEAR


## gs-sim's frame, which also follows [member FcTickBudget.shed_now] and charges `arena.audio`.
func _make_frame() -> Node:
	var made := FcSideLoops.make_native(&"GSSimFcAudioFrame", &"watch") as Node
	if made != null:
		made.call(&"watch", desk, self, FcFrameProbe, FcTickBudget, SHED_FAR_PER_FRAME)
	return made

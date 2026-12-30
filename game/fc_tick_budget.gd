extends RefCounted

const FcSideLoops := preload("fc_side_loops.gd")

## How many physics ticks a solo frame may run to keep the game on wall-clock time. [b]Why it exists.[/b] Solo capped `Engine.max_physics_steps_per_frame` at 2 and the engine drops whatever the cap leaves: a 59 ms frame at 66 Hz is owed 4 ticks, got 2, and the simulation ran at half speed (16v16 bots, 17 fps).
## The engine's default (8) catches up, but a catch-up that costs more than the frame makes the next frame slower still. So the cap follows the measured cost of a tick: as many steps as fit in [constant PHYSICS_BUDGET_SEC], never under [constant MIN_STEPS] and never over [member max_steps].
## When a tick costs more than the tick is long nothing can keep real time and the simulation slows by exactly the shortfall; only a cheaper tick fixes that. [method note_frame] says so in the log once frames keep dropping owed ticks.

const MIN_STEPS := 2
## The default of [member max_steps].
const MAX_STEPS := 8
## Cvar `fc_tick_max_steps`: below [constant MIN_STEPS] trades simulation speed for frame rate
## when a tick is too dear to run twice a frame (1 = one tick per frame). 0 = no limit: the budget alone decides.
static var max_steps := MAX_STEPS
const CHANNEL := "arena.tick_budget"
## Wall time a frame may spend ticking while it catches up.
const PHYSICS_BUDGET_SEC := 0.045
## Weight of the newest tick in the cost average.
const SMOOTHING := 0.1
## A single tick counts for at most this many times the running cost: one hitched tick (a first-use build, a stall of 300 ms) is not a price the next ticks pay, and with the newest-tick weight above it would have held the cap at the floor for twenty frames.
## A real rise in cost still moves the average, doubling in about seven ticks.
const OUTLIER := 2.0
## Share of a tick's length its cost may take before the bots think less often.
const LOAD_HEADROOM := 0.8
const MAX_LOAD_SCALE := 2.0
## While frames keep dropping owed ticks (see [method note_frame]) the thinning bots' periods stretch up to this,
## past [constant MAX_LOAD_SCALE]: the cost-based stretch alone stops at 2 and a 27 ms tick stays behind.
const BEHIND_SCALE := 3.0
## How fast [method shed] rises per frame that dropped ticks and falls per frame that did not. It falls five
## times slower than it rises, so shedding does not flap on and off around the point where ticks just fit.
const SHED_RISE := 0.05
const SHED_FALL := 0.01
## From this [method shed] on, cosmetic per-tick work is dropped (FcAudioManager's distant one-shots).
const SHED_ON := 0.5

## [method shed] of the running solo game, 0 anywhere else. Read by cosmetic code only: nothing that decides
## the simulation or what goes on the wire may look at it.
static var shed_now := 0.0

## Cvar `cl_shed_slow_frames`: a client of a server sheds the same distant one-shots while its frames run longer than [constant SLOW_FRAME_TICKS] ticks. Its simulation is the server's and keeps wall-clock time, so it
## is never "behind" the way a solo game is, yet a long frame then gathers every far shot and footstep of the ticks it spans. On by default only in a browser, where joined frames run that long.
static var shed_slow_frames := GSPlatform.is_web()
const SLOW_FRAME_TICKS := 4.0

## Cvar `sv_max_physics_steps`: the most ticks a server-only process's frame runs to catch up (16, a quarter second
## at 66 Hz; the engine's 8 dropped every tick a 130 ms stall owed, so a sim host fell behind real time after a boot or
## shot hitch and never made it up); 0 = no limit. Set only where [member server_process] is true, so a client in the same process keeps its cap.
const SERVER_STEPS := 16
## The engine refuses 0, so "no limit" is a count no frame reaches.
const UNLIMITED_STEPS := 1 << 30
## True in a process that only serves (FcServer, the sim host): set before the module loads.
static var server_process := false
## Cvar `sv_tick_budget_ms`: wall time a server frame may spend catching up. The step cap follows the measured tick cost
## (budget / cost, never over `sv_max_physics_steps`), so ticks that cost 15 ms do not make 16-step, 240 ms frames
## that starve the network and the frame clock. 0 = off: only `sv_max_physics_steps` caps the frame.
static var server_budget_ms := 100
## Cvar `sv_load_shed`: 1 = a server whose ticks cost more than their length (or whose frames drop owed ticks) stretches
## its bots' think periods ([method load_scale]); 0 = never. Bots only think less often: hit reg and lag comp are untouched.
static var server_shed := true
## `sv_max_physics_steps` as last applied (0 = no limit), the ceiling of [method server_steps].
static var server_limit := SERVER_STEPS


## Applies `sv_max_physics_steps` [param steps] (0 = no limit) when this process is only a server.
static func apply_server_steps(steps: int) -> void:
	if not server_process:
		return
	if steps < 0:
		push_error("sv_max_physics_steps must be 0 (no limit) or more, got %d" % steps)
		return
	server_limit = steps
	Engine.max_physics_steps_per_frame = steps if steps > 0 else UNLIMITED_STEPS

## The measured cost and the shedding (gs-sim); one per budget.
var _native: Object = FcSideLoops.make_native(&"GSSimFcTickCost", &"steps_for")


## The cap for the next frame given what a tick just cost; [param tick_cost_sec] is one
## tick's wall time.
# native-twin: GSSimFcTickCost.steps_for
func steps_for(tick_cost_sec: float) -> int:
	return _native.steps_for(tick_cost_sec, max_steps)


## The cap for a server's next frame given what its ticks just cost ([param tick_cost_sec], 0 = none ran): as many
## as fit in `sv_tick_budget_ms`, at least [constant MIN_STEPS], at most `sv_max_physics_steps` ([member server_limit]).
# native-twin: GSSimFcTickCost.server_steps
func server_steps(tick_cost_sec: float) -> int:
	return _native.server_steps(tick_cost_sec, server_limit, server_budget_ms)


# native-twin: GSSimFcTickCost.cost
func cost() -> float:
	return _native.cost()


## How much to stretch the bots' think periods (GSBotThinkTier.load_scale) for the cost measured so far:
## 1 while a tick fits in [constant LOAD_HEADROOM] of its [param period_sec], else the overshoot, so a tick that
## costs 1.5 periods asks the thinning bots for 1.5 times the periods. Capped at [constant MAX_LOAD_SCALE].
# native-twin: GSSimFcTickCost.load_scale
func load_scale(period_sec: float) -> float:
	return _native.load_scale(period_sec)


## The smoothed cost of one tick in seconds (0 until one ran).
# native-twin: GSSimFcTickCost.cost
func cost_sec() -> float:
	return _native.cost()


## One physics tick ran in the frame being drawn.
# native-twin: GSSimFcTickCost.note_tick
func note_tick() -> void:
	_native.note_tick()


## One frame of [param frame_sec] wall time was drawn after the ticks counted by [method note_tick], under a cap
## of [param cap] steps. A frame that ran its whole cap and was still owed more dropped ticks: the game is
## behind, and [method shed] rises; it falls again once frames stop dropping. Returns [method shed].
# native-twin: GSSimFcTickCost.note_frame
func note_frame(frame_sec: float, period_sec: float, cap: int) -> float:
	var said: PackedFloat64Array = _native.note_frame(frame_sec, period_sec, cap)
	if said[1] > 0.0:
		_say_behind(period_sec, cap)
	return said[0]


## Loud once per spell: the game is running slower than the clock, and only a cheaper tick or a higher cap ends it.
# hot-script: hook once a spell of dropped ticks
func _say_behind(period_sec: float, cap: int) -> void:
	GSLog.warn(CHANNEL, "solo game behind real time: frames drop owed ticks, so it runs slower than the clock",
		{"tick_ms": snappedf(cost() * 1000.0, 0.01), "period_ms": snappedf(period_sec * 1000.0, 0.01),
			"cap": cap, "fc_tick_max_steps": max_steps})


## [method note_frame] for a client of a server: a frame longer than [constant SLOW_FRAME_TICKS] ticks counts as
## behind. Returns [method shed].
# native-twin: GSSimFcTickCost.note_slow_frame
func note_slow_frame(frame_sec: float, period_sec: float) -> float:
	return _native.note_slow_frame(frame_sec, period_sec)


## 0 while the game keeps wall-clock time, towards 1 the longer frames have been dropping owed ticks. What may
## be shed with it is only work that changes nothing in the simulation: the thinning bots' think periods (which
## [method load_scale] already stretches with cost) and cosmetic sound.
# native-twin: GSSimFcTickCost.shed
func shed() -> float:
	return _native.shed()

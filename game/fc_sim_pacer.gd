extends RefCounted

## Paces the sim host's frames to its tick rate and records why a tick came late (`Engine.max_fps` 0: the only limiter). The wait is gs-sim's
## `GSSimPacer`: one high-resolution sleep and about 0.6 ms of spin a frame, where Godot's limiter sleeps on the OS timer (15.6 ms on Windows),
## which bunched ticks. This file asks for it and words its report.

## The sleep [method timer_is_coarse] measures (usec).
const STEP_USEC := 1000
## A spin loop held off its core for twice this is starvation (usec).
const STALL_USEC := 1000
## A timer whose 1 ms sleeps overshoot by more than this (usec, the median of [constant PROBE_SLEEPS]) is coarse.
const COARSE_USEC := 2000
const PROBE_SLEEPS := 9
## The columns of [method window], as `GSSimPacer.window` orders them (usec).
enum { GAPS, GAP_P50, GAP_P95, GAP_MAX, LATE, OVER_MAX, STALLS, STALL_MAX, SPIN, FRAMES, FRAMES_OVER, WALL }

## Whether the frames wait here; only after [method open].
var enabled := false
## A late frame starts the next one at once; false waits a whole period after it, as before (`--sim_pace_catchup 0`).
var catch_up := true
var _native: Object = null


## Makes gs-sim's pacer, which holds a 1 ms OS timer resolution while it lives (Windows). False without it: the engine paces.
func open() -> bool:
	if not ClassDB.class_exists(&"GSSimPacer"):
		return false
	_native = ClassDB.instantiate(&"GSSimPacer")
	return _native != null


## What gs-sim's process settings set at boot (its one line, e.g. "process qos 1: power throttling off, timer 1 ms,
## priority normal"), or "" before or without them.
var boot := ""
var _qos: Object = null


## Calls gs-sim's `GSSimTimer.apply_process_qos(mode)` when the library has it. On Windows, mode 1 opts the process out of power throttling (EcoQoS),
## holds a 1 ms timer and raises the priority class to at least normal; mode 2 raises it to at least above normal. So a windowless server child is not
## slowed after the boot probe ran. Elsewhere it sets nothing and says so.
func apply_process_qos(mode: int) -> bool:
	if mode <= 0 or not ClassDB.class_exists(&"GSSimTimer") or not ClassDB.class_has_method(&"GSSimTimer", &"apply_process_qos"):
		return false
	_qos = ClassDB.instantiate(&"GSSimTimer")  # holds the timer resolution it asked for while the server lives
	if _qos == null:
		return false
	var got: Dictionary = _qos.call(&"apply_process_qos", mode)
	boot = str(got.get("line", ""))
	return true


## How the wait sleeps, for the `SIM_HOST_PACE` line and the BEHIND line's frames; ends with what the Windows boot set.
# native-twin: GSSimPacer.sleep_line
func path() -> String:
	var wait := "paced here: GSSimPacer %s + spin" % _native.call(&"sleep_line") if enabled else "paced by the engine"
	return wait + ("; boot: " + boot if boot != "" else "")


## Whether the OS timer is coarse (Windows' default 15.6 ms tick): the median overshoot of a few 1 ms sleeps.
## `--sim_pace auto` (the default) paces here only then; a fine timer leaves the engine's own pacing, which on a
## shared box keeps a core free for the client.
static func timer_is_coarse() -> bool:
	var overs: Array[int] = []
	for i in PROBE_SLEEPS:
		var t0 := Time.get_ticks_usec()
		OS.delay_usec(STEP_USEC)
		overs.append(Time.get_ticks_usec() - t0 - STEP_USEC)
	overs.sort()
	return overs[PROBE_SLEEPS / 2] > COARSE_USEC


## Call once per physics tick (from `_physics_process`).
# native-twin: GSSimPacer.note_tick
func note_tick() -> void:
	if _native != null:
		_native.call(&"note_tick")


## Call once per frame, last thing in `_process`: waits until the next tick is due. The span names the wait in a profile, so it does not read as
## frame time nobody owns.
# native-twin: GSSimPacer.pace
func pace(rate: int) -> void:
	if not enabled:
		return
	var waited: int = _native.call(&"pace", rate, catch_up)
	GSFrameCost.span(&"sim.pace_wait", Time.get_ticks_usec() - waited, waited)


## This window's numbers, in the order of [constant GAPS] and the rest; all 0 without the pacer.
# native-twin: GSSimPacer.window
func window(rate: int) -> PackedInt64Array:
	if _native != null:
		return _native.call(&"window", rate)
	var none := PackedInt64Array()
	var _n := none.resize(WALL + 1)
	return none


## `SIM_HOST_PACE`: the spread of the gaps between ticks in the window against the period, the worst sleep overshoot
## and the worst stall of the spin loop (a descheduled thread), and the share of the window spent spinning.
## Resets the window.
func window_line(rate: int) -> String:
	var w := window(rate)
	var line := "SIM_HOST_PACE ms | tick gap p50 %.2f p95 %.2f max %.2f, late %d/%d (over 1.5 periods) | sleep overshoot max %.2f, spin stalls %d max %.2f, spin %d%%, frames over a period %d/%d | %s" % [
		w[GAP_P50] / 1000.0, w[GAP_P95] / 1000.0, w[GAP_MAX] / 1000.0, w[LATE], w[GAPS],
		w[OVER_MAX] / 1000.0, w[STALLS], w[STALL_MAX] / 1000.0, roundi(w[SPIN] * 100.0 / maxi(w[WALL], 1)),
		w[FRAMES_OVER], w[FRAMES], path()]
	reset_window()
	return line


# native-twin: GSSimPacer.reset_window
func reset_window() -> void:
	if _native != null:
		_native.call(&"reset_window")


## [method cause] of this window, or nothing without the pacer.
func window_cause(over: int, n: int, rate: int, gap_max: int, tick_max: int, step_cap: int) -> String:
	if not enabled:
		return ""
	var w := window(rate)
	return cause(over, n, w[FRAMES_OVER], w[FRAMES], w[STALL_MAX], w[OVER_MAX], 1000000 / maxi(rate, 1), gap_max, tick_max, step_cap)


## The likely cause of a window that fell behind: a tick dearer than its budget, a descheduled thread (CPU contention), overshooting sleeps (a coarse
## timer), or none seen. [param over] of [param n] ticks, or [param frames_over] of [param frames] frames, cost more than the budget; the times are
## usec against [param period].
static func cause(over: int, n: int, frames_over: int, frames: int, stall_max: int, over_max: int, period: int,
		gap_max: int = 0, tick_max: int = 0, step_cap: int = 16) -> String:
	if n > 0 and over * 20 >= n:
		return "ticks too dear (%d of %d over the budget): fewer bots or a lower solo_tick_tiers" % [over, n]
	if frames > 0 and frames_over * 20 >= frames:
		return "frames too dear (%d of %d took over a period outside the wait; a tick plus the rest of the process): fewer bots or a lower solo_tick_tiers" % [frames_over, frames]
	if gap_max >= period * maxi(step_cap, 1):
		if tick_max * 2 >= gap_max:
			return "one tick of %.1f ms (a frame gap of %.1f ms past the step cap): a game event built inside the tick; run --sim_slow_tick to name it" % [tick_max / 1000.0, gap_max / 1000.0]
		return "one frame gap of %.1f ms past the step cap, the dearest tick %.1f ms: a stall outside the tick (a load, a build or the box); run --sim_slow_tick to name it" % [gap_max / 1000.0, tick_max / 1000.0]
	if stall_max >= maxi(period / 4, STALL_USEC * 2):
		return "starved: the sim thread was off a core for up to %.1f ms (the render client or other programs hold the cores)" % (stall_max / 1000.0)
	if over_max >= maxi(period / 4, STALL_USEC * 2):
		return "timer: sleeps overshoot by up to %.1f ms (a coarse OS timer)" % (over_max / 1000.0)
	return "ticks cheap and no stall seen: the engine's own pacing or the box"

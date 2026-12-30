extends RefCounted
## Every player's net pull in one gs-sim call a tick ([code]fc_net_pull_roster.gd[/code]), to the bit the per-player pulls
## ([code]headless_netpull_batch_parity[/code]). A player gs-sim leaves pulls alone; the nets are Objects so the scripts make no compile cycle.

const CHANNEL := "fc.net_pull"
const FcNativePhases := preload("fc_native_phases.gd")
const FcNetPullRoster := preload("fc_net_pull_roster.gd")
const Roles := preload("fc_weapon_roles.gd")
const FcSideLoops := preload("fc_side_loops.gd")

static var _roster: FcNetPullRoster = null
static var _native: Object = null
static var _walk: Object = null
static var _native_tried := false


## gs-sim's [code]GSSimFpsNetPullBatch[/code], which holds the players' rows, or null without it (said once in the log).
static func native() -> Object:
	if not _native_tried:
		_native_tried = true
		if ClassDB.class_exists(&"GSSimFpsNetPullBatch"):
			_native = ClassDB.instantiate(&"GSSimFpsNetPullBatch")
		else:
			GSLog.warn(CHANNEL, "gs-sim has no GSSimFpsNetPullBatch (library missing or older): every player pulls alone")
	return _native


## Pulls every net in [param nets] that somebody reads this tick (gs-sim's `fc_tick/asks.rs`) and marks [param tick] pulled: gs-sim all it
## can in one call, the others by their own script. Returns how many were pulled.
# native-twin: GSSimFcTickNet.pull_all
static func pull_all(nets: Array, tick: int) -> int:  # perf-lint: allow untyped_array callers pass plain and typed net lists (parity suite + bridge)
	if _roster == null:
		_roster = FcNetPullRoster.new()  # perf-lint: allow alloc once per run, on the first pull
		_walk = FcSideLoops.make_native(&"GSSimFcTickNet", &"pull_all")
	return _walk.pull_all(_roster, native(), nets, tick, GSFpsNetSync.timer_scale, Roles, FcNativePhases,
		FcNativePhases.US_PULL, FcNativePhases.SNAPSHOTS)


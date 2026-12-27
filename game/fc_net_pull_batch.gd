extends RefCounted
## Every player's net pull in one gs-sim call a tick ([code]fc_net_pull_roster.gd[/code]), to the bit the per-player pulls
## ([code]headless_netpull_batch_parity[/code]). A player gs-sim leaves pulls alone; the nets are Objects so the scripts make no compile cycle.

const CHANNEL := "fc.net_pull"
const FcNativePhases := preload("fc_native_phases.gd")
const FcNetPullRoster := preload("fc_net_pull_roster.gd")
const Roles := preload("fc_weapon_roles.gd")

static var _roster: FcNetPullRoster = null
static var _native: Object = null
static var _native_tried := false
static var _sent_ids: Array[StringName] = []
static var _sent := false


## gs-sim's [code]GSSimFpsNetPullBatch[/code], which holds the players' rows, or null without it (said once in the log).
static func native() -> Object:
	if not _native_tried:
		_native_tried = true
		if ClassDB.class_exists(&"GSSimFpsNetPullBatch"):
			_native = ClassDB.instantiate(&"GSSimFpsNetPullBatch")
		else:
			GSLog.warn(CHANNEL, "gs-sim has no GSSimFpsNetPullBatch (library missing or older): every player pulls alone")
	return _native


## Pulls every net in [param nets] whose [code]batch_wants(tick)[/code] says so and marks [param tick] pulled: gs-sim all it
## can in one call, the others by their own script. Returns how many were pulled.
# native-twin: GSSimNetPullRoster.pull
static func pull_all(nets: Array, tick: int) -> int:  # perf-lint: allow untyped_array callers pass plain and typed net lists (parity suite + bridge)
	if _roster == null:
		_roster = FcNetPullRoster.new()  # perf-lint: allow alloc once per run, on the first pull
	_roster.taken = 0
	var left := nets
	if native() != null:
		var t_pull := Time.get_ticks_usec() if FcNativePhases.timing else 0
		_sync_wire()
		left = _roster.pull(nets, tick, _native, GSFpsNetSync.timer_scale)
		if t_pull != 0:
			FcNativePhases.native_us[FcNativePhases.US_PULL] += Time.get_ticks_usec() - t_pull
	var alone := 0
	# One answer per bridge: every player on it asks about the same snapshot.
	var bridge: Object = null
	var due := true
	for net: Object in left:
		if net.bridge != bridge:
			bridge = net.bridge
			due = bridge == null or bridge.snapshot_due()
		if net.batch_wants(tick, due):
			net.pull()
			net._batched_tick = tick
			alone += 1
	if _roster.taken > 0:
		FcNativePhases.tally(FcNativePhases.SNAPSHOTS, true)
	return _roster.taken + alone


## Hands gs-sim the wire table when Roles has rebuilt it (every build is a new array).
static func _sync_wire() -> void:
	var ids := Roles.wire_ids()
	if not _sent or not is_same(ids, _sent_ids):
		_native.set_wire_ids(ids)
		_sent_ids = ids
		_sent = true

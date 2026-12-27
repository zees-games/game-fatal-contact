extends RefCounted
## The native server tick's master switch and startup report (docs/native-server-tick.md): `sv_native_tick`
## 1/0 writes every phase cvar of this build; a later phase cvar write overrides until the master is written.
## A phase is "absent" (cvars unregistered), "fallback" (gs-sim class/method missing; warns once) or native.

const CHANNEL := "arena.native_tick"
const MASTER := "sv_native_tick"

## id: the phase. cvars: its switches (1 = native). classes: the gs-sim classes it needs. opt_in: the master never turns it on (only off) and the
## coverage suite does not expect it; the mirror stays opt-in until its casts match the physics space on every map (fc_trace_mirror.gd). methods:
## [class, method] pairs a too-old library lacks.
const PHASES: Array[Dictionary] = [
	{"id": "players", "cvars": ["sv_native_players", "sv_native_slots", "sv_native_activity", "sv_native_player_pass",
		"sv_native_post_head", "sv_native_players_rows", "sv_native_lanes", "sv_wide_lanes",
		"sv_native_weapon_lanes", "sv_native_weapon_spread", "sv_native_fire", "sv_native_vitals",
		"sv_native_weapon_clock", "sv_native_settled", "sv_native_turns", "sv_native_walk", "sv_native_walk_quiet", "sv_native_walk_held", "sv_native_walk_rows", "sv_native_walk_spread", "sv_native_walk_commands", "sv_native_walk_context", "sv_native_walk_leave", "sv_native_walk_quiet_leave", "sv_native_walk_turns", "sv_native_walk_told", "sv_native_walk_views", "sv_native_guard", "sv_native_reload", "sv_native_use_clocks", "sv_native_pre_states", "sv_native_fill", "sv_native_leave", "sv_native_walk_roster", "sv_native_gun_roster", "sv_native_turn_roster", "sv_native_roster_reads"],
		"classes": ["GSSimServerTick"], "methods": [["GSSimServerTick", "activity_note"], ["GSSimServerTick", "pre"],
		["GSSimServerTick", "post_head"]]},
	{"id": "mirror", "cvars": ["sv_trace_mirror"], "opt_in": true,
		"classes": ["GSSimTraceMirror", "GSSimFpsBody"], "methods": [["GSSimFpsBody", "set_trace_mirror"]]},
	{"id": "motor", "cvars": ["motor_native", "sv_native_motor_state", "motor_native_tick", "motor_native_full", "fc_hull_native",
		"fc_posture_native", "fc_mechanics_native", "fc_tick_events"],
		"classes": ["GSSimFpsBody", "GSSimMotorBatch"], "methods": []},
	{"id": "bots", "cvars": ["bot_native", "bot_native_brain", "bot_native_sense", "bot_native_recall", "bot_native_roam", "bot_native_style", "bot_native_calm", "bot_native_fight", "bot_native_goal", "bot_native_body", "bot_native_walk", "bot_native_fetch", "bot_native_solver", "bot_native_mlp", "bot_native_pickup", "bot_native_drops",
		"bot_native_unstick", "bot_native_act", "bot_native_think", "fc_bot_pvs_native", "bot_native_think_mt", "bot_native_think_all",
		"bot_native_refresh", "bot_native_contacts", "fc_hull_grid_native", "bot_native_resident",
		"bot_native_setup", "bot_native_gather", "bot_native_proj", "bot_native_tier_rows"],
		"classes": ["GSSimBotSenses", "GSSimBotMind"], "methods": []},
	{"id": "shots", "cvars": ["sv_native_shots", "sv_native_unlag", "sv_native_projectiles"],
		"classes": ["GSSimShots", "GSSimUnlagRing"], "methods": []},
	{"id": "snapshots", "cvars": ["net_pack_native", "sv_net_pull_native", "sv_net_pull_weapons_native",
		"sv_net_pull_content_native", "sv_native_snapshots", "sv_net_pull_apply_native", "sv_net_pull_batch",
			"sv_net_pull_resident", "sv_net_pull_rest_native", "sv_net_pull_states_native", "sv_net_pull_roster", "sv_net_submit_batch", "sv_killview_native"],
		"classes": ["GSSimFpsNetPack", "GSSimSnapshotCodec"], "methods": []},
]

## Phase cvars whose gs-sim path is not 1, by what it is: `fc_tick_events` 1 is the script's own table.
const NATIVE_LEVELS: Dictionary[String, int] = {"fc_tick_events": 2}

## The class every gs-sim build registers; without it the library is not loaded at all.
const LIBRARY_PROBE := "GSSimFpsBody"

## Indices into PHASES, native_calls and script_calls (P1 players .. P6 snapshots).
const PLAYERS := 0
const MIRROR := 1
const MOTOR := 2
const BOTS := 3
const SHOTS := 4
const SNAPSHOTS := 5

static var _warned := false
## Per-phase call counts since the process started (or reset_calls): one per tick or per call the
## phase's dispatch made, native or GDScript fallback. Printed once at the end of the run.
static var native_calls := PackedInt64Array([0, 0, 0, 0, 0, 0])
static var script_calls := PackedInt64Array([0, 0, 0, 0, 0, 0])
static var _calls_printed := false
## Microseconds inside three native calls (US_*), kept while [member timing] is on (a profiler recording).
static var timing := false
static var native_us := PackedInt64Array([0, 0, 0])
const US_FILL := 0
const US_THINK := 1
const US_PULL := 2
## The server's console once the switches are registered, for whoever says why a phase runs in script.
static var console_ref: WeakRef = null


## Counts one dispatch of [param phase] (PLAYERS .. SNAPSHOTS). Hot path: no allocation.
static func tally(phase: int, native: bool) -> void:
	if native:
		native_calls[phase] += 1
	else:
		script_calls[phase] += 1


## Says that [param cvar] is on but gs-sim has no [param class_id], so its script runs. Each caller asks for its class once.
static func warn_lacks(cvar: String, class_id: String) -> void:
	GSLog.warn(CHANNEL, "%s is on but gs-sim has no %s (library missing or older): the script runs" % [cvar, class_id])


## Says that [param what] stays off: its code is only in gs-sim's [param class_id]. Each caller asks for its class once.
# hot-script: hook logs once for a class gs-sim lacks, never in a tick
static func warn_off(what: String, class_id: String) -> void:
	GSLog.warn(CHANNEL, "%s: off, gs-sim has no %s (library missing or older)" % [what, class_id])


static func reset_calls() -> void:
	native_calls.fill(0)
	script_calls.fill(0)
	_calls_printed = false


## `players=native/script mirror=0/0 motor=1500/0 ...` in PHASES order.
static func calls_line() -> String:
	var parts := PackedStringArray()
	for i: int in PHASES.size():
		parts.append("%s=%d/%d" % [PHASES[i]["id"], native_calls[i], script_calls[i]])
	return " ".join(parts)


## Prints `FC_NATIVE_TICK_CALLS <calls_line>` once per run, only if any phase dispatched.
static func print_calls_once() -> void:
	if _calls_printed:
		return
	var any := false
	for i: int in native_calls.size():
		if native_calls[i] > 0 or script_calls[i] > 0:
			any = true
			break
	if not any:
		return
	_calls_printed = true
	print("FC_NATIVE_TICK_CALLS ", calls_line())  # check-logging: allow print (end-of-run summary)


## The bench's end-of-run lines: `SIM_HOST_NATIVE <status_line> | end`, then the call counts.
## Built only when the bench quits, never per frame.
static func print_bench_end(console: GSConsole) -> void:
	print("SIM_HOST_NATIVE %s | end" % status_line(console))  # check-logging: allow print (bench end line)
	print_calls_once()

## Registers (or adopts) the master, applies it and prints the startup line. Call last in the
## module load, after every phase cvar exists.
static func install(module: GSModule) -> GSConVar:
	var console: GSConsole = module.console
	console_ref = weakref(console)
	var master: GSConVar = console.find_cvar(MASTER)
	var adopted := master != null
	if master == null:
		master = module.add_cvar(MASTER, "1",
			"1: every server tick phase (players, collision mirror, motor, bots, shots, snapshots) runs in gs-sim where its library has it; 0: every phase runs the GDScript fallback. Each phase's own cvar still overrides until this is written again",
			GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0)
	else:
		# An older branch registered this name for the motor-state switch alone; it keeps that
		# meaning and gains the master's. Its default may be 0 without that library, which must
		# not force every other phase off, so only an explicit write applies 0.
		GSLog.warn(CHANNEL, "sv_native_tick was already registered (motor-state switch); it now also drives every phase")
	master.changed.connect(func(_old: String, new_value: String) -> void:
		apply(console, new_value.to_float() >= 0.5)
		GSLog.info(CHANNEL, status_line(console)))
	if master.get_bool() or not adopted:
		apply(console, master.get_bool())
	var line := status_line(console)
	print("FC_NATIVE_TICK ", line)  # check-logging: allow print (startup report the benches grep)
	_warn_fallbacks(console)
	return master


## Writes every registered phase cvar to its native level (1, or [constant NATIVE_LEVELS]) or 0 (off); the native paths
## still check their library at the call site, so on without it is the fallback, never an error.
static func apply(console: GSConsole, on: bool) -> void:
	for phase: Dictionary in PHASES:
		if on and phase.get("opt_in", false):
			continue
		for name: String in phase["cvars"]:
			if name == MASTER:
				continue
			var cvar: GSConVar = console.find_cvar(name)
			if cvar != null:
				cvar.force_set(str(NATIVE_LEVELS.get(name, 1)) if on else "0")


## One row per phase: {id, status: "native" | "fallback" | "absent", reason}.
static func report(console: GSConsole) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var master: GSConVar = console.find_cvar(MASTER)
	var master_on := master == null or master.get_bool()
	var library := ClassDB.class_exists(LIBRARY_PROBE)
	for phase: Dictionary in PHASES:
		out.append(_phase_row(console, phase, master_on, library))
	return out


static func _phase_row(console: GSConsole, phase: Dictionary, master_on: bool, library: bool) -> Dictionary:
	var id: String = phase["id"]
	var present: Array[GSConVar] = []
	var off := ""
	for name: String in phase["cvars"]:
		var cvar: GSConVar = console.find_cvar(name)
		if cvar == null:
			continue
		present.append(cvar)
		var level: int = NATIVE_LEVELS.get(name, 1)
		if off.is_empty() and (not cvar.get_bool() or level > 1 and cvar.get_float() < level):
			off = "%s %s" % [name, cvar.get_string() if level > 1 else "0"]
	var cvars: Array = phase["cvars"]
	if present.is_empty():
		return {"id": id, "status": "absent", "reason": "not in this build (no %s)" % cvars[0]}
	if not library:
		return {"id": id, "status": "fallback", "reason": "gs-sim library not loaded"}
	for cls: String in phase["classes"]:
		if not ClassDB.class_exists(cls):
			return {"id": id, "status": "fallback", "reason": "library missing %s" % cls}
	for pair: Array in phase["methods"]:
		if not ClassDB.class_has_method(pair[0], pair[1]):
			return {"id": id, "status": "fallback", "reason": "API too old: %s.%s" % [pair[0], pair[1]]}
	if not master_on and not off.is_empty():
		return {"id": id, "status": "fallback", "reason": "%s 0" % MASTER}
	if not off.is_empty():
		return {"id": id, "status": "fallback", "reason": ("opt-in, " if phase.get("opt_in", false) else "") + off}
	var runtime := _runtime_off(id)
	if not runtime.is_empty():
		return {"id": id, "status": "fallback", "reason": "runtime off: %s" % runtime}
	return {"id": id, "status": "native", "reason": ""}


## The script-side switches the cvars drive, read back: a cvar can say 1 while the addon's own
## availability check (library too old for the full tick) keeps the script path.
static func _runtime_off(id: String) -> String:
	match id:
		"motor":
			if not GSFpsPhysicsBody.native_enabled:
				return "GSFpsPhysicsBody.native_enabled"
			var body: Script = GSFpsPhysicsBody
			if body.has_method(&"native_tick_available") and not body.call(&"native_tick_available"):
				return "GSFpsPhysicsBody.native_tick_available()"
		"bots":
			if not GSBotWorld.native_enabled:
				return "GSBotWorld.native_enabled"
		"snapshots":
			if (GSFpsNetSync as Script).get(&"native_pack") == false:
				return "GSFpsNetSync.native_pack"
	return ""


## `master=1 native=[motor, bots] fallback=[shots: library missing GSSimShots] absent=[players]`.
static func status_line(console: GSConsole) -> String:
	var master: GSConVar = console.find_cvar(MASTER)
	var native := PackedStringArray()
	var fallback := PackedStringArray()
	var absent := PackedStringArray()
	for row: Dictionary in report(console):
		match row["status"]:
			"native":
				native.append(row["id"])
			"fallback":
				fallback.append("%s: %s" % [row["id"], row["reason"]])
			_:
				absent.append("%s: %s" % [row["id"], row["reason"]])
	return "master=%s native=[%s] fallback=[%s] absent=[%s] lanes=%s" % [
		master.get_string() if master != null else "?", ", ".join(native), "; ".join(fallback), "; ".join(absent), lanes_status(console)]


## Which path answers the weapon lanes (`sv_native_lanes`): `native`, or `script (why)`. Not a phase requirement: an older gs-sim,
## gs-weapon or fc-weapons keeps the players phase native and only this ask in script.
static func lanes_status(console: GSConsole) -> String:
	var cvar: GSConVar = console.find_cvar("sv_native_lanes")
	if cvar == null or not cvar.get_bool():
		return "script (sv_native_lanes 0)"
	if GSAddonApi.build_level("fc_weapons") < 74 or GSAddonApi.build_level("gs_weapon") < 79:
		return "script (weapon addons too old)"
	if not ClassDB.class_exists(&"GSSimWeaponLanes"):
		return "script (gs-sim lacks GSSimWeaponLanes)"
	return "native"


static func _warn_fallbacks(console: GSConsole) -> void:
	if _warned:
		return
	var why := PackedStringArray()
	for row: Dictionary in report(console):
		if row["status"] != "native" and not String(row["reason"]).begins_with("opt-in"):
			why.append("%s (%s)" % [row["id"], row["reason"]])
	if why.is_empty():
		return
	_warned = true
	GSLog.warn(CHANNEL, "server tick phases on the GDScript path: " + ", ".join(why))


extends RefCounted
## What the players call, the motor, the bots and the snapshots ran in gs-sim and in script, for the profiler's
## "Native vs script" section (gs-profiler, core/gs_profiler_lanes.gd). It reads counters the lanes keep anyway, at a recording's
## start and end; the clocks around the native calls run only between them ([method clocks]) and turn no native path off.

const FcNativePhases := preload("fc_native_phases.gd")
const FcNativeTick := preload("fc_native_tick.gd")
const FcPlayerPass := preload("fc_player_pass.gd")
const FcRosterFill := preload("fc_roster_fill.gd")
const FcRosterTurn := preload("fc_roster_turn.gd")
const FcBotCommands := preload("fc_bot_commands.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcBotContacts := preload("fc_bot_contacts.gd")
const FcHullGrid := preload("fc_hull_grid.gd")
const FcNetPullOwn := preload("fc_net_pull_own.gd")
const FcNativeVitals := preload("fc_native_vitals.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const FcPostHeadPass := preload("fc_post_head_pass.gd")
const FcRosterGuns := preload("fc_roster_guns.gd")
const FcRosterLeave := preload("fc_roster_leave.gd")
const FcSettledPass := preload("fc_settled_pass.gd")
const FcSpreadPass := preload("fc_spread_pass.gd")
const FcWalkRows := preload("fc_walk_rows.gd")
const FcWalkSpans := preload("fc_walk_spans.gd")
const Batch: Script = preload("res://addons/gs_player_controller/fp/nodes/gs_fps_controller_batch.gd")

## By path: a gs-profiler older than its lanes simply has no such section.
const LANES := "res://addons/gs_profiler/core/gs_profiler_lanes.gd"


## Hands the lanes to the profiler, once per process however often it is called.
static func install() -> void:
	if ResourceLoader.exists(LANES):
		(load(LANES) as Script).call(&"add_source", "fc", rows)


## The clocks around the native calls, on for a recording's length.
static func clocks(on: bool) -> void:
	FcNativePhases.timing = on
	# By name: an older gs-player-controller has no such clock.
	if Batch.get(&"native_timers") != null:
		Batch.set(&"native_timers", on)


## One row per lane, running totals ([code]{lane, native, script, usec, why}[/code]).
static func rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var why := _reasons()
	for i: int in FcNativePhases.PHASES.size():
		var id: String = FcNativePhases.PHASES[i]["id"]
		out.append({"lane": "phase " + id, "native": FcNativePhases.native_calls[i], "script": FcNativePhases.script_calls[i],
			"why": why.get(id, [])})
	var us := FcNativePhases.native_us
	out.append({"lane": "roster fill", "native": FcRosterFill.calls, "script": maxi(FcNativeTick.player_calls - FcRosterFill.calls, 0),
		"usec": us[FcNativePhases.US_FILL], "why": _fill_why()})
	out.append({"lane": "player start rows", "native": FcPlayerPass.fill_calls, "script": FcPlayerPass.hook_calls,
		"why": ["a player overrides pre_head or pre_apply, or sv_native_players_rows is 0"] if FcPlayerPass.hook_calls > 0 else []})
	out.append({"lane": "roster turn", "native": FcRosterTurn.taken, "script": FcRosterTurn.refused, "why": _turn_why()})
	out.append(_controller("controller begin", "native_begins", "roster_begins", "native_begin_us"))
	out.append(_controller("controller end", "native_ends", "roster_ends", "native_end_us"))
	out.append({"lane": "bot thinks", "native": FcBotCommands.native_thinks, "script": FcBotCommands.script_thinks,
		"usec": us[FcNativePhases.US_THINK], "why": ["the think table declined the tick"] if FcBotCommands.script_thinks > 0 else []})
	out.append({"lane": "snapshot pull", "native": FcNativePhases.native_calls[FcNativePhases.SNAPSHOTS],
		"script": FcNativePhases.script_calls[FcNativePhases.SNAPSHOTS], "usec": us[FcNativePhases.US_PULL], "why": why.get("snapshots", [])})
	if FcNetPullOwn.native != null:
		out.append({"lane": "own net pull", "native": FcNetPullOwn.native.taken(), "script": 0, "why": []})
	return out


## A bench's last line: every lane of [method rows] as name=native/script, then the finer counters no phase count shows.
## [param tick]: the server's native tick ([code]GSSimServerTick[/code]), null for none.
static func print_bench_end(tick: Object) -> void:
	FcRosterTurn.print_bench_end()
	var parts: Array[String] = []
	for row: Dictionary in rows():
		parts.append("%s=%d/%d" % [String(row["lane"]).replace(" ", "_"), row["native"], row["script"]])
	print("FC_NATIVE_LANES " + " ".join(parts))  # check-logging: allow print (bench end line)
	var head := FcPostHeadPass.counters(tick)
	print("FC_NATIVE_TURNS " + " ".join([  # check-logging: allow print (bench end line)
		"heads=%d/%d" % [head.x, FcPlayerBody.head_script], "head_misses=%d" % head.y, "head_fast=%d" % FcPlayerBody.head_fast,
		"guns=%d" % FcRosterGuns.ended, "clock_skips=%d" % FcPlayerRow.clock_skips,
		"vitals=%d" % FcNativeVitals.steps, "leave=%d/%d" % [FcRosterLeave.taken, FcRosterLeave.refused],
		"settled=%d" % FcSettledPass.turns, "quiet=%d" % FcSettledPass.quiets,
		"spans=%d" % FcWalkSpans.taken, "spans_quiet=%d" % FcWalkSpans.quiet_taken,
		"lean=%d" % FcWalkRows.left_lean, "lean_quiet=%d" % FcWalkRows.quiet_lean, "walk_ticks=%d" % FcWalkRows.passes,
		"spread=%d/%d" % [FcSpreadPass.ticks + FcSpreadPass.due_ticks, FcSpreadPass.declines],
		"hull_rows=%d" % FcHullGrid.batch_rows, "hull_faults=%d" % FcHullGrid.batch_faults,
		"proj_ticks=%d" % FcBotContacts.proj_ticks]))


## Phase id -> why it may run in script: the phase report's own reason, then every switch of the phase that is off.
static func _reasons() -> Dictionary[String, Array]:
	var out: Dictionary[String, Array] = {}
	var held: Variant = FcNativePhases.console_ref.get_ref() if FcNativePhases.console_ref != null else null
	if held == null:
		var why: Array[String] = ["this process runs no server: its switches are not registered"]
		if not ClassDB.class_exists(FcNativePhases.LIBRARY_PROBE):
			why = ["gs-sim library not loaded"]
		for phase: Dictionary in FcNativePhases.PHASES:
			out[phase["id"]] = why
		return out
	var console: GSConsole = held
	for row: Dictionary in FcNativePhases.report(console):
		out[row["id"]] = [row["reason"]] if row["reason"] != "" else []
	for phase: Dictionary in FcNativePhases.PHASES:
		for name: String in phase["cvars"]:
			var cvar: GSConVar = console.find_cvar(name)
			var line := name + " 0"
			if cvar != null and not cvar.get_bool() and not _said(out[phase["id"]], line):
				out[phase["id"]].append(line)
	return out


static func _said(why: Array, line: String) -> bool:
	return why.any(func(said: String) -> bool: return said.ends_with(line))


static func _fill_why() -> Array[String]:
	var why: Array[String] = []
	if not FcRosterFill.enabled:
		why.append("sv_native_fill 0")
	if not GSSim.has(&"roster_fill"):
		why.append("gs-sim has no GSSimRosterFill")
	if not FcPlayerPass.states_fill:
		why.append("sv_native_pre_states 0")
	if FcNativeTick.player_calls > FcRosterFill.calls and why.is_empty():
		why.append("a surf map's rides or the activity lane being off, at those ticks")
	return why


static func _turn_why() -> Array[String]:
	var why: Array[String] = []
	if not FcRosterTurn.enabled:
		why.append("sv_native_turn_roster 0")
	if not GSSim.has(&"roster_turn"):
		why.append("gs-sim has no GSSimRosterTurn")
	if FcPlayerBody.head_verify:
		why.append("a verify switch runs both paths")
	if FcRosterTurn.refused > 0:
		why.append("turns gs-sim handed back (a hook of the player's own, or an event only script handles)")
		why.append_array(FcRosterTurn.refusals())
	return why


## One of the controller batch's halves: [param native] of the [param all] rows ran in gs-sim.
static func _controller(lane: String, native: String, all: String, usec: String) -> Dictionary:
	var ran := int(Batch.get(native))
	var script := maxi(int(Batch.get(all)) - ran, 0)
	var out := {"lane": lane, "native": ran, "script": script,
		"why": _left_why() if script > 0 else []}
	if not Batch.get(&"native_roster"):
		out["why"] = ["GSFpsControllerBatch.native_roster is off"]
	var spent: Variant = Batch.get(usec)
	if spent != null:
		out["usec"] = int(spent)
	return out


## What gs-sim left tick starts to the script for, counted since the batches were made (a row left at its start ends in script too).
static func _left_why() -> Array[String]:
	# By name: an older gs-player-controller or gs-sim does not count them.
	var counted: Dictionary = Batch.call(&"refusals") if Batch.has_method(&"refusals") else {}
	if counted.is_empty():
		return ["rows with a hook, an effect, an outside velocity or a change to report"]
	var parts: Array[String] = []
	for why: String in counted:
		parts.append("%s %d" % [why, counted[why]])
	return ["left by gs-sim since the start: " + ", ".join(parts)]

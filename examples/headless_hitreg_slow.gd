extends "headless_hitreg_hosted.gd"

## headless_hitreg_hosted against a server that keeps only 56 of its 66 ticks a second (`--sim_slow_fps 56`, pace
## 0.85): the owner's 2026-12-12 match, whose server held 55.4-57.5 of 66 for eight minutes while the shots' rewinds
## drifted onto targets the client had run past (target_ahead 143, target_held 191) and view ticks the server had not
## stood (unrecorded 85). A client that follows the slow server's pace draws inside the samples it has; this checks the
## server's own count of how each named target was stood, from the moment the client's clock follows that pace.
##
## unrecorded is not a named target's error and is not counted: it is the ring path (a target the client did not name),
## and the server's view tick is `min(base, tick) - lag`, never past its own tick, so the ring always holds an entry at
## or before it; unrecorded means the body was reset after that tick (a respawn or teleport). On 2026-12-12's runs every
## unrecorded id was a bystander logged "dead since N" a window before, never the tap's target.

const SLOW_FPS := 56
## The largest share of the named-target rewinds that may land past the client's newest sample of the target.
const AHEAD_SHARE_MAX := 0.05
## What a server at [constant SLOW_FPS] must hold in every BEHIND window of play for the share above to measure the
## client's pace following: at least this share of SLOW_FPS's ticks a second, and no frame gap over [constant STALL_MAX_MSEC].
## On a loaded PH (2026-12-12) the server ran 29-54 of 66 with frame gaps of 1.0-3.7 s; every one of the 41 named rewinds
## past the samples had the target's newest sample equal to the room's newest (room_newer == pair end, 41 of 41): the
## client had drawn past everything it had received while no snapshot came, a stall, not the pace this suite is about.
const PACE_HELD_SHARE := 0.9
const STALL_MAX_MSEC := 250.0
## The client's clock follows the slow server once its pace is below this (56/66 is 0.85; 1.0 is "not following").
const PACE_FOLLOWED := 0.95
## How long the client may take to follow: gs-net 33's pace_hold fits its line over 10.5 s.
const PACE_WAIT_SEC := 30.0

## The server log's length when the client's clock followed the server's pace: play is measured from there. Before it
## (6.7-9 s after the join on 2026-12-12) the client ran 0.8-1.1 s past its samples, and those two shots held every
## target_ahead and target_held of the run (11 of 11); the 25 steady windows after it held none.
var _played_from := 0


func _suite() -> String:
	return "headless_hitreg_slow"


func _server_cvars() -> PackedStringArray:
	return PackedStringArray(["sv_shot_rewind_log_sec=2"])


func _start_client() -> bool:
	FcSimHost.ask_slow_fps = SLOW_FPS
	return await super()


## Waits until the client's clock follows the slow server's pace (a state, not a time), then marks where play starts.
func _taps(g: Object) -> void:
	var bridge: Object = _client.get("bridge")
	var net: Object = bridge.get("net") if bridge != null else null
	var clock: Object = net.get("clock") if net != null else null
	var can := clock != null and clock.has_method("server_pace")
	var followed := can and await _until(func() -> bool: return float(clock.call("server_pace")) < PACE_FOLLOWED, PACE_WAIT_SEC)
	_check(followed, "precondition: the client's clock follows the slow server's pace (below %.2f) within %.0f s" % [PACE_FOLLOWED, PACE_WAIT_SEC],
		"pace %s" % (str(clock.call("server_pace")) if can else "unavailable (gs-net below 33)"))
	var log_file := FileAccess.open(ProjectSettings.globalize_path(FcSimHost.server_log), FileAccess.READ)
	_played_from = int(log_file.get_length()) if log_file != null else 0
	print("  client clock follows the server: pace %s, play measured from server log byte %d" % [str(clock.call("server_pace")) if can else "?", _played_from])
	await super(g)


func _print_server_lines() -> void:
	super()
	var text := FileAccess.get_file_as_string(ProjectSettings.globalize_path(FcSimHost.server_log)).substr(_played_from)
	var counts := played_rewind_counts(text)
	var ahead := int(counts.get("target_ahead", 0)) + int(counts.get("target_held", 0))
	var named := ahead + int(counts.get("target", 0))
	var share := float(ahead) / float(maxi(named, 1))
	print("  slow server rewinds in play: %s; ahead %d of %d named (%.1f%%); whole run %s" % [counts, ahead, named, share * 100.0, rewind_counts(text, true)])
	_check(named > 0, "the slow server stood named targets for the taps", str(counts))
	var stalls := played_stalls(text)
	print("  slow server in play: %s" % stalls)
	var steady := int(stalls.windows) > 0 and float(stalls.slowest) >= PACE_HELD_SHARE * SLOW_FPS and float(stalls.gap_max) <= STALL_MAX_MSEC
	_check(steady, "precondition: the server held %d fps in play (every window at least %.0f ticks/s, no frame gap over %.0f ms), so the rewinds below measure pace following, not a stalling box" % [SLOW_FPS, PACE_HELD_SHARE * SLOW_FPS, STALL_MAX_MSEC], str(stalls))
	if not steady:
		return
	_check(share <= AHEAD_SHARE_MAX, "behind a server at 56 of 66 ticks, at most %.0f%% of the named rewinds in play land past the client's samples" % (AHEAD_SHARE_MAX * 100.0),
		"target_ahead %s, target_held %s of %d (unrecorded %s, bystanders reset, not counted)" % [counts.get("target_ahead", 0), counts.get("target_held", 0), named, counts.get("unrecorded", 0)])


## The counts of a server log's first or last ([param last]) "hitscan rewinds fell back" line, `{key: count}`; empty when
## there is none.
static func rewind_counts(text: String, last: bool) -> Dictionary:
	var at := text.rfind("hitscan rewinds fell back") if last else text.find("hitscan rewinds fell back")
	if at < 0:
		return {}
	var counts := {}
	for word in text.substr(at).get_slice("\n", 0).split(" ", false):
		if word.contains("=") and word.get_slice("=", 1).is_valid_int():
			counts[word.get_slice("=", 0)] = word.get_slice("=", 1).to_int()
	return counts


## The counts added between a log's first rewind line and its last (the suite hands it the log from [member _played_from]).
static func played_rewind_counts(text: String) -> Dictionary:
	var first := rewind_counts(text, false)
	var counts := rewind_counts(text, true)
	for key in counts:
		counts[key] = int(counts[key]) - int(first.get(key, 0))
	return counts


## The server's BEHIND windows after a log's first rewind line (play): how many, the slowest ticks a second and the largest
## frame gap, `{windows, slowest, gap_max}`.
static func played_stalls(text: String) -> Dictionary:
	var out := {"windows": 0, "slowest": INF, "gap_max": 0.0}
	var at := text.find("hitscan rewinds fell back")
	if at < 0:
		return out
	for line in text.substr(at).split("\n", false):
		if not line.contains("SIM_HOST BEHIND"):
			continue
		var rate := line.get_slice("real time: ", 1).get_slice(" of ", 0)
		var gap := line.get_slice("gap max ", 1).get_slice(" ms", 0)
		if not rate.is_valid_float() or not gap.is_valid_float():
			continue
		out.windows = int(out.windows) + 1
		out.slowest = minf(float(out.slowest), rate.to_float())
		out.gap_max = maxf(float(out.gap_max), gap.to_float())
	return out


func _end() -> void:
	FcSimHost.ask_slow_fps = 0
	await super()

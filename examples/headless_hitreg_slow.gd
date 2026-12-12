extends "headless_hitreg_hosted.gd"

## headless_hitreg_hosted against a server that keeps only 56 of its 66 ticks a second (`--sim_slow_fps 56`, pace
## 0.85): the owner's 2026-12-12 match, whose server held 55.4-57.5 of 66 for eight minutes while the shots' rewinds
## drifted onto targets the client had run past (target_ahead 143, target_held 191) and view ticks the server had not
## recorded yet (unrecorded 85). A client that follows the slow server's pace draws inside the samples it has; this
## checks the server's own count of how each named target was stood.

const SLOW_FPS := 56
## The largest share of the named-target rewinds that may land past the client's newest sample or the server's newest tick.
const AHEAD_SHARE_MAX := 0.05


func _suite() -> String:
	return "headless_hitreg_slow"


func _server_cvars() -> PackedStringArray:
	return PackedStringArray(["sv_shot_rewind_log_sec=2"])


func _start_client() -> bool:
	FcSimHost.ask_slow_fps = SLOW_FPS
	return await super()


func _print_server_lines() -> void:
	super()
	var counts := last_rewind_counts(FileAccess.get_file_as_string(ProjectSettings.globalize_path(FcSimHost.server_log)))
	var ahead := int(counts.get("target_ahead", 0)) + int(counts.get("target_held", 0)) + int(counts.get("unrecorded", 0))
	var named := ahead + int(counts.get("target", 0))
	var share := float(ahead) / float(maxi(named, 1))
	print("  slow server rewinds: %s; ahead %d of %d named (%.1f%%)" % [counts, ahead, named, share * 100.0])
	_check(named > 0, "the slow server stood named targets for the taps", str(counts))
	_check(share <= AHEAD_SHARE_MAX, "behind a server at 56 of 66 ticks, at most %.0f%% of the named rewinds land past the client's samples or the server's ticks" % (AHEAD_SHARE_MAX * 100.0),
		"target_ahead %s, target_held %s, unrecorded %s of %d" % [counts.get("target_ahead", 0), counts.get("target_held", 0), counts.get("unrecorded", 0), named])


## The counts on the last "hitscan rewinds fell back" line of a server log, `{key: count}`; empty when there is none.
static func last_rewind_counts(text: String) -> Dictionary:
	var at := text.rfind("hitscan rewinds fell back")
	if at < 0:
		return {}
	var counts := {}
	for word in text.substr(at).get_slice("\n", 0).split(" ", false):
		if word.contains("=") and word.get_slice("=", 1).is_valid_int():
			counts[word.get_slice("=", 0)] = word.get_slice("=", 1).to_int()
	return counts


func _end() -> void:
	FcSimHost.ask_slow_fps = 0
	await super()

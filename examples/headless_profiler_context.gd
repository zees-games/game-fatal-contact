extends GSGameCheckSuite

const FcProfilerContext := preload("../game/fc_profiler_context.gd")

## The profiler reports what perf work needs: the game and the gs-sim natives in every report's context, gs-sim's
## native timers in extras, and none of it failing where the library is missing.
## Run: [code]./game.sh test headless_profiler_context[/code]

const FcAudioManager := preload("../game/fc_audio_manager.gd")
const FcGame := preload("../game/fc_game.gd")
const FcModes := preload("../game/fc_modes.gd")
const FcFrameProbe := preload("../game/fc_frame_probe.gd")
const FcNativesStamp := preload("../game/fc_natives_stamp.gd")

const SECTIONS := 5
const CHECKS := 50

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the profiler's context")
	_test_natives()
	await _test_report()
	_test_degrades()
	_test_roster()
	await _test_audio()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _section(title: String) -> void:
	_entered += 1
	print("")
	print(title)


func _done() -> void:
	_completed += 1


func _test_natives() -> void:
	_section("the natives line says what runs")
	var n := FcProfilerContext.natives()
	for key: String in ["loaded", "stamp", "status", "hull_native", "fc_hull_native"]:
		_check(n.has(key), "natives has %s" % key)
	_check(str(n.status).begins_with("gs-sim:"), "the status is gs_sim_status()", str(n.status))
	_check(n.fc_hull_native == ("1" if n.hull_native else "0"), "the hull cvar matches the flag")
	_check(n.loaded == ClassDB.class_exists(&"GSSimFpsBody"), "loaded follows the class")
	var stamp_file := FcNativesStamp.DIR + ".natives-" + FcNativesStamp.platform()
	_check(FcNativesStamp.platform().contains("-"), "the stamp names a platform", FcNativesStamp.platform())
	if FileAccess.file_exists(stamp_file):
		var want := FileAccess.get_file_as_string(stamp_file).strip_edges().get_slice(" ", 0)
		_check(n.stamp == want and n.stamp != "unknown", "the natives stamp is the bootstrap's tag, never unknown", str(n.stamp))
		_check(str(n.status).contains("version=%s" % want), "the status line carries the same tag", str(n.status))
	else:
		_check(true, "no stamp file in this checkout: nothing to compare")
		_check(true, "no stamp file in this checkout: nothing to compare")
	_done()


func _test_report() -> void:
	_section("a recording's report carries the game and the natives")
	var prof := GSProfiler.new()
	prof.config = GSProfilerConfig.new()
	prof.config.record_dir = "user://profiles_ctx_test"
	add_child(prof)
	FcProfilerContext.install(prof, null, null)
	_check(FcFrameProbe.lap(&"x", FcFrameProbe.lap_start()) == 0, "outside a recording a sub-span reads no clock")
	_check(prof.start_recording(0.2).ok, "a recording starts")
	_check(not FcFrameProbe.fine, "a recording leaves the sub-spans off unless asked")
	_check(prof.config.per_unit == "players" and is_equal_approx(prof.config.unit_target_us, FcProfilerContext.PLAYER_TARGET_US), "the report rates cost per player against the target")
	for i in 6:
		await get_tree().process_frame
	var report := prof.build_report()
	_check(report.get("context", {}).has("game") and report.context.game.get("game") == "arena", "context.game names the game", str(report.get("context", {}).keys()))
	_check(report.context.has("culling") and report.context.culling.has_all(["r_vis_mode", "occlusion_culling", "occluder_triangles", "pvs_clusters"]), "context.culling says what culls the map", str(report.context.get("culling", {})))
	_check(report.context.has("natives") and report.context.natives.has("status"), "context.natives has the status")
	_check(report.context.has("audio") and report.context.audio.has("driver") and report.context.audio.has("latency_ms"), "context.audio has the driver and its latency")
	_check(report.context.get("build", {}).has("commit") and report.context.build.get("source") in ["git", "stamp", "unknown"], "context.build has the commit and where it came from", str(report.context.get("build", {})))
	_check(report.context.get("build", {}).get("addons") is Dictionary, "context.build lists the addons' commits")
	_check(report.context.get("launch") is Array, "context.launch has the launch arguments")
	_check(report.context.get("machine", {}).has("os") and report.context.machine.has("cpu"), "context.machine has os and cpu")
	var native: Variant = report.get("extras", {}).get("native", {})
	if ClassDB.class_exists(&"GSSimFpsBody"):
		_check(native is Dictionary and native.has("tick") and native.tick.has("us_each"), "extras.native has the tick timer")
	else:
		_check(native is Dictionary and (native as Dictionary).is_empty(), "no library: extras.native is empty")
	var res := prof.stop_recording()
	_check(res.ok, "the recording writes")
	_check(not FcFrameProbe.fine, "the sub-spans are off again after the recording")
	_check(FileAccess.file_exists(String(res.value).get_basename() + ".txt"), "a text report is beside the JSON")
	var text := FileAccess.get_file_as_string(String(res.value).get_basename() + ".txt")
	_check(text.contains("gs-sim:"), "the text report shows the natives line")
	FcFrameProbe.fine_on_record = true
	_check(prof.start_recording(0.2).ok, "a recording that asks for the sub-spans starts")
	_check(FcFrameProbe.fine and FcFrameProbe.lap(&"x", FcFrameProbe.lap_start()) > 0, "asked for, a recording turns the sub-spans on")
	prof.stop_recording()
	FcFrameProbe.fine_on_record = false
	_check(not FcFrameProbe.fine, "and off again when it stops")
	prof.queue_free()
	_done()


func _test_degrades() -> void:
	_section("no profiler, no library: no errors")
	FcProfilerContext.install(null, null, null)
	var plain := Node.new()
	FcProfilerContext.install(plain, null, null)
	plain.free()
	_check(true, "install on nothing returns")
	_check(FcProfilerContext.game_context(null).get("game") == "arena", "no game still names the game")
	if not ClassDB.class_exists(&"GSSimFpsBody"):
		FcProfilerContext.begin_native()
		_check(FcProfilerContext.end_native(null).is_empty(), "the timer hook reports nothing without the library")
	else:
		_check(true, "library present: the timers are covered above")
	_done()


class _Roster extends RefCounted:
	var ids: Array[int] = []

	func player_ids() -> Array[int]:
		return ids


class _ModeGame extends RefCounted:
	var mode: Object = null
	var mode_id: StringName = &"ffa"


class _Bridge extends RefCounted:
	var bots: Array[int] = []

	func bot_ids() -> Array[int]:
		return bots


class _Holder extends RefCounted:
	var audio: Node = null


func _test_roster() -> void:
	_section("bots are counted from the roster, hosted here or not")
	var roster := _Roster.new()
	roster.ids = [1, 2, FcGame.BOT_SESSION_BASE + 1, FcGame.BOT_SESSION_BASE + 2, FcGame.BOT_SESSION_BASE + 3]
	var remote := FcProfilerContext.game_context(roster, _Bridge.new())
	_check(remote.bots == 3, "a client of a remote server counts the server's bots", str(remote))
	_check(remote.bots_hosted == 0, "and says it hosts none")
	_check(remote.players == 5, "players is the whole roster")
	var bridge := _Bridge.new()
	bridge.bots = [FcGame.BOT_SESSION_BASE + 1, FcGame.BOT_SESSION_BASE + 2, FcGame.BOT_SESSION_BASE + 3]
	var host := FcProfilerContext.game_context(roster, bridge)
	_check(host.bots == 3 and host.bots_hosted == 3, "a host counts the same bots once", str(host))
	roster.ids = [7]
	_check(FcProfilerContext.game_context(roster, null).bots == 0, "no bots, no bridge: zero")
	# The live mode, not the `mode_id` export default: a CTF match reported "ffa" in every profile.
	var ctf := _ModeGame.new()
	ctf.mode = FcModes.by_id_or_default(&"ctf")
	_check(FcProfilerContext.game_context(ctf).get("mode") == "ctf", "a CTF match reports ctf, not the export default", str(FcProfilerContext.game_context(ctf)))
	var unset := _ModeGame.new()
	unset.mode_id = &"tdm"
	_check(FcProfilerContext.game_context(unset).get("mode") == "tdm", "no mode yet: the mode_id default is named")
	_done()


func _test_audio() -> void:
	_section("sound is a span and a line of context")
	var manager := FcAudioManager.new()
	manager.catalogue = GSAudioCatalogue.new()
	manager.mixer = GSAudioMixer.new()
	add_child(manager)
	_check(manager.setup().ok, "Fatal Contact's manager sets up")
	var holder := _Holder.new()
	holder.audio = manager
	var ctx := FcProfilerContext.audio_context(holder)
	for key: String in ["driver", "mix_rate", "latency_ms", "sink", "playing", "capacity"]:
		_check(ctx.has(key), "audio context has %s" % key, str(ctx.keys()))
	_check(FcProfilerContext.audio_context(null).has("driver"), "no manager still names the driver")
	# The profiler freed above turns the cost table off as it leaves: let it go first.
	await get_tree().process_frame
	await get_tree().process_frame
	var was := GSFrameCost.enabled
	GSFrameCost.reset()
	GSFrameCost.enabled = true
	var _h := manager.play(&"nothing_by_this_name")
	manager._process(0.0)
	var cost: Dictionary = GSFrameCost.take().get(&"arena.audio", {})
	var seen := int(cost.get("calls", 0)) == 2
	GSFrameCost.enabled = was
	GSFrameCost.reset()
	_check(seen, "a played sound and the reap are charged to arena.audio")
	manager.queue_free()
	_done()

extends Node

## The solo game as a player runs it (the client beside its own sim host), changed through delivered maps from the M menu
## one after another, each change timed: the fetch, the host's answer, the client's build, the first life. Exits 1 when a
## change fails, the link drops or the server process dies; on any of those it prints the host's state and its log's tail.
## [codeblock] godot --headless --path . res://tools/sim_host_rotation.tscn -- [--maps hill-classic,cp-orange-final] [--bots 4] [/codeblock]
## Content comes from the game's standalone origin and key (gs-game's content.json), as a delivered game's does.
## [code]--cold_fetch 1[/code] gives this run an empty pack cache of its own (removed at the end), so every change downloads its
## map as a first-time player's does; [code]--pack_cache <dir>[/code] names the cache instead and keeps it. Both are gs-cloud's
## [code]GS_CLOUD_CACHE_DIR[/code], set before either process starts its content client: the sim server inherits it.
## A cold run also hides the local map roots (`FcImportedMaps.LOCAL_ENV`), or a machine with the maps/imported link would
## build every map from the link and fetch nothing.

const FcSimHost := preload("../game/fc_sim_host.gd")
const FcMaps := preload("../game/fc_maps.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const FcLoadTimeline := preload("../game/fc_load_timeline.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcHostStages := preload("../game/fc_host_stages.gd")

const DEFAULT_MAPS := "cp-orange-horizon,harrington,cp-orange-final,hill-classic"
const STEP_LIMIT_SEC := 240.0
## The whole run's wall budget (--budget): every wait is cut to what is left, so the tool reports and exits before the
## caller's timeout kills it (a killed run under hv prints nothing at all).
const BUDGET_SEC := 600.0

var _client: Node = null
var _failed := 0
var _worst_frame_usec := 0
var _last_usec := 0
var _deadline_msec := 0
var _answer: GSResult = null
## The per-run cache of [code]--cold_fetch[/code], removed by [method _end]; empty when the run uses a named or shared one.
var _cold_dir := ""


func _ready() -> void:
	GSLog.set_level(GSLog.Level.WARN)
	# A cold change's client half is gs-cloud's sync: its start and finish lines (files, bytes, seconds) name it.
	GSLog.set_channel_level("cloud.dl", GSLog.Level.INFO)
	GSLog.set_channel_level("cloud.mount", GSLog.Level.INFO)
	var _scratch := FcPresentation.use_scratch_settings("sim_host_rotation")
	_use_pack_cache()
	_deadline_msec = Time.get_ticks_msec() + int(float(_arg("--budget", str(BUDGET_SEC))) * 1000.0)
	_run.call_deferred()


## Points both processes' content cache at [code]--pack_cache[/code], or at a fresh per-run directory under
## [code]--cold_fetch 1[/code]; leaves the shared cache alone otherwise.
func _use_pack_cache() -> void:
	var dir := _arg("--pack_cache", "")
	if dir == "" and _arg("--cold_fetch", "0") == "1":
		dir = ProjectSettings.globalize_path("user://sim_host_rotation_cold/%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
		_cold_dir = dir
		OS.set_environment(FcImportedMaps.LOCAL_ENV, "0")
		FcImportedMaps.rescan()
	if dir == "":
		return
	var _made := DirAccess.make_dir_recursive_absolute(dir)
	OS.set_environment("GS_CLOUD_CACHE_DIR", dir)
	# The client installs its content client only with a display (a player's), so this headless one could not
	# fetch the announced map, failed the sync and fell back to dm_box. Install it here, as a player's would be.
	var _cloud := GSGameStandaloneContent.install(self)
	print("sim_host_rotation: pack cache %s%s" % [dir, " (cold, removed at the end)" if _cold_dir != "" else ""])


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last_usec > 0:
		_worst_frame_usec = maxi(_worst_frame_usec, now - _last_usec)
	_last_usec = now


func _run() -> void:
	FcSimHost.forced = 1
	FcSimHost.ask_map = "dm_box"
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("offline_bots", int(_arg("--bots", "4")))
	_client.set("mouse_capture_override", true)
	add_child(_client)
	var t0 := Time.get_ticks_msec()
	if not await _until(func() -> bool: return _client.get("game") != null, 180.0):
		_fail("the client never built", _host_state())
		_end()
		return
	# The menu asks the server only once the player is in and the host console attached (FcClient._bind_host_console).
	if not await _until(func() -> bool: return _client.get("host_console") != null and _client.get("player") != null, 120.0):
		_fail("no host console after the join", _host_state())
		_end()
		return
	print("sim_host_rotation: joined and built in %.1f s" % _sec(t0))
	# The change is measured on a settled client: asked under the join's cover, its worst frame was the join's own warm-up
	# (headless reads the 27 weapon models inline, 100-760 ms a frame), not the change's.
	var settled := await _until(func() -> bool:
		var gate: Object = _client.get("gate")
		return gate == null or bool(gate.call("is_open")), 120.0)
	print("sim_host_rotation: cover lifted in %.1f s%s" % [_sec(t0), "" if settled else " (still closed, going on)"])
	var host: Node = _client.get("_sim_host")
	var pid: int = int(host.get("_pid"))
	for key in _arg("--maps", DEFAULT_MAPS).split(",", false):
		if not await _step(key, host, pid):
			break
	_end()


## One change to the delivered map [param key]: false when the game cannot go on after it.
func _step(key: String, host: Node, pid: int) -> bool:
	var def := FcMaps.delivered_def(_published_key(key))
	if def == null:
		_fail("%s is a published map or key" % key)
		return true
	var id := String(def.id)
	FcLoadTimeline._marks.clear()
	_worst_frame_usec = 0
	var t0 := Time.get_ticks_msec()
	var t0_unix := int(Time.get_unix_time_from_system() * 1000.0)
	_answer = null
	_ask_change(id)
	var _came := await _until(func() -> bool: return _answer != null, STEP_LIMIT_SEC)
	var changed: GSResult = _answer if _answer != null else GSResult.fail(GSError.CODE_TIMEOUT, "no answer in %.0f s" % _sec(t0))
	var answered := _sec(t0)
	var built := changed.ok and await _until(func() -> bool:
		var g: Object = _client.get("game")
		return g != null and g.get("map") != null and String(g.get("map").get("id")) == id, STEP_LIMIT_SEC)
	var built_sec := _sec(t0)
	var alive := built and await _until(func() -> bool:
		var p: Object = _client.get("player")
		return p != null and bool(p.call("is_alive")), 60.0)
	var link: Object = host.get("link")
	var linked := link != null and bool(link.call("is_playing"))
	var running := OS.is_process_running(pid)
	print("sim_host_rotation: %s  answer %s in %.1f s, built %.1f s, alive %s, link %s, server %s, worst client frame %d ms%s" % [
		key, "ok" if changed.ok else "FAIL", answered, built_sec, str(alive), "up" if linked else "DOWN",
		"running" if running else "GONE", _worst_frame_usec / 1000, "" if changed.ok else " (%s)" % changed.error.message])
	print("  marks: %s" % _marks_line(t0))
	print("  host: %s" % _host_stages_line(t0_unix))
	if not (changed.ok and built and alive and linked and running):
		_fail("%s changed, built and played" % key, _host_state())
	return linked and running


## [param key] as published (`owner/fc-surf-dm-maps-<id>@version`) when it is a bare map id such as `hill-classic`.
func _published_key(key: String) -> String:
	if key.contains("@"):
		return key
	for published in FcMaps.published_keys():
		var def := FcMaps.delivered_def(published)
		if def != null and String(def.id) == key:
			return published
	return key


## The menu's change, its answer kept in [member _answer] so [method _step] can stop waiting for one that never comes.
func _ask_change(id: String) -> void:
	_answer = await _client.call("change_from_menu", StringName("map:" + id))


func _marks_line(t0: int) -> String:
	var parts := PackedStringArray()
	for m: Array in FcLoadTimeline._marks:
		parts.append("+%.1f %s" % [(int(m[0]) - t0) / 1000.0, str(m[2]) if m[3] == null else "%s: %s" % [m[2], m[3]]])
	return ", ".join(parts)


## The sim server's `SIM_HOST_STAGE` lines (game/fc_host_stages.gd) stamped at or after [param t0_unix], on the client's
## step clock: the host's stages of this change, and the gap each one closed.
func _host_stages_line(t0_unix: int) -> String:
	var parts := PackedStringArray()
	for line in FileAccess.get_file_as_string(FcSimHost.server_log).split("\n", false):
		if not line.begins_with(FcHostStages.PREFIX):
			continue
		var rest := line.trim_prefix(FcHostStages.PREFIX)
		var at := rest.find(" ")
		var unix := int(rest.substr(0, at))
		if unix >= t0_unix:
			parts.append("+%.1f %s" % [(unix - t0_unix) / 1000.0, rest.substr(at + 1)])
	return ", ".join(parts) if not parts.is_empty() else "(no SIM_HOST_STAGE lines)"


func _host_state() -> String:
	var host: Node = _client.get_node_or_null("SimHost") if _client != null else null
	var parts := PackedStringArray()
	if host != null:
		var link: Object = host.get("link")
		parts.append("up %s, pid %d, link %s" % [str(host.get("up")), int(host.get("_pid")),
			"none" if link == null else ("playing" if bool(link.call("is_playing")) else "not playing")])
	var lines := FileAccess.get_file_as_string(FcSimHost.server_log).strip_edges().split("\n", false)
	parts.append("server log %s, last: %s" % [ProjectSettings.globalize_path(FcSimHost.server_log),
		" | ".join(lines.slice(maxi(lines.size() - 25, 0)))])
	return "; ".join(parts)


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := mini(Time.get_ticks_msec() + int(seconds * 1000.0), _deadline_msec)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())


func _sec(from_msec: int) -> float:
	return (Time.get_ticks_msec() - from_msec) / 1000.0


func _fail(what: String, detail: String = "") -> void:
	_failed += 1
	print("  [FAIL] %s%s" % [what, ("  (" + detail + ")") if detail != "" else ""])


func _arg(name: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--" + name.trim_prefix("--"))
	return args[at + 1] if at >= 0 and at + 1 < args.size() else fallback


func _end() -> void:
	FcSimHost.forced = -1
	FcSimHost.ask_map = ""
	if _client != null:
		_client.queue_free()
	if _cold_dir != "":
		var _gone := GSPaths.remove_tree(_cold_dir)
	print("sim_host_rotation: %s" % ("ok" if _failed == 0 else "%d failure(s)" % _failed))
	get_tree().quit(1 if _failed > 0 else 0)

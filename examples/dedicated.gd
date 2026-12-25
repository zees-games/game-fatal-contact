extends "dedicated_module_and_bots.gd"


const SECTIONS := 16
const CHECKS := 206


class _Account extends RefCounted:
	var uid := "suite:banned"
	var is_guest := false


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact dedicated server")
	print("")

	var probe: Array = []
	if not _is_exit_probe():
		probe = await _run_exit_probe()

	# A member's site avatar, translated into this game's schema. The site's document is the
	# Kenney skins spelt `skin-c`; without a translation every member is stock here.
	var site_avatars = preload("res://game/fc_avatars.gd")
	var site_doc := GSAvatar.make(&"builtin")
	site_doc.set_part(&"top", &"skin-c")
	site_doc.set_part(&"face", &"skin-k")
	var as_ours: GSAvatar = site_avatars.from_site(site_doc)
	_check(
		as_ours != null and site_avatars.schema().validate(as_ours).ok and as_ours.part_in(&"body") == &"fc_body_kenney_c" and as_ours.part_in(&"head") == &"fc_head_kenney_k",
		"a member's site avatar becomes this game's, and its schema accepts it",
		str(as_ours.to_dict()) if as_ours != null else "null"
	)
	var unknown_skin := GSAvatar.make(&"builtin")
	unknown_skin.set_part(&"top", &"skin-z")
	unknown_skin.set_part(&"face", &"skin-z")
	var not_site := GSAvatar.make(&"elsewhere")
	not_site.set_part(&"top", &"skin-c")
	_check(
		site_avatars.from_site(unknown_skin) == null and site_avatars.from_site(not_site) == null,
		"a skin this game does not draw, or a document that is not the site's, is stock"
	)

	_check_old_part_ids(site_avatars)

	_cleanup()

	var built := await _build()

	if built:
		_test_module_loaded()
		await _test_live_tickrate()
		_test_profiler_commands()
		_test_client_spawn()
		await _test_services()
		await _check_ban_follows_the_account()
		await _test_maps_and_vote()
		_test_map_rotation_file()
		_test_finish_round_waits_for_a_live_round()
		_test_query()
		await _test_browser()
		await _test_commands()
		_test_match_cvars()
		await _test_loadout_command()
		await _test_bots()
		_test_unload()
		_test_no_message_preloads_itself()
		await _test_freed_game_tick()

	if not probe.is_empty():
		_test_exits_clean(probe)

	_teardown()
	_cleanup()

	# The copy of this suite that the exit probe runs does not run the probe itself.
	var probe_copy := _is_exit_probe()
	_report_sections(_entered, _finished, SECTIONS - (1 if probe_copy else 0), CHECKS - (EXIT_PROBE_CHECKS if probe_copy else 0))


# --- Exiting clean ----------------------------------------------------------------


func _exit_probe_seconds() -> int:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--exit-probe-seconds")
	if at >= 0 and at + 1 < args.size() and args[at + 1].is_valid_int():
		return maxi(1, args[at + 1].to_int())
	return EXIT_PROBE_SECONDS


## Runs this same suite in a fresh process: `[exit code, its stdout, its stderr, whether it
## had to be killed, the seconds it was allowed]`.
##
## A leak is reported after `quit()`, so only another process can check a run's exit. It runs
## first, before this run opens a port, so the two never contend for a socket.
##
## Not `OS.execute`: it blocks until the copy exits, and an outer `timeout` then orphaned the
## copy holding the suite's directory and port. Godot dies on SIGTERM without running a line
## of script, so there are two deadlines: coreutils `timeout` around the copy (status 124),
## and this loop's own for a platform without it. `execute_with_pipe` captures output; it is
## drained on every pass because a full 64 KiB pipe blocks the copy's next print. The copy's
## stdin is held open by this process, which is why every suite turns the stdin console off.
func _run_exit_probe() -> Array:
	var seconds := _exit_probe_seconds()
	print("(running this suite once more in a fresh process, to read what it leaves at exit — %d s allowed)" % seconds)
	var scene := scene_file_path if scene_file_path != "" else "res://examples/dedicated.tscn"
	var exe := OS.get_executable_path()
	var args := PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		scene, "--", EXIT_PROBE_FLAG,
	])
	var wrapped := false
	for wrapper: String in ["/usr/bin/timeout", "/bin/timeout"]:
		if FileAccess.file_exists(wrapper):
			var outer := PackedStringArray(["--kill-after=10", str(seconds), exe])
			outer.append_array(args)
			exe = wrapper
			args = outer
			wrapped = true
			break

	var proc := OS.execute_with_pipe(exe, args, false)
	if proc.is_empty():
		return [-1, "", "could not start %s" % exe, false, seconds]
	var pid: int = proc["pid"]
	var pipes: Array[FileAccess] = [proc["stdio"], proc["stderr"]]
	var bytes: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
	var deadline := Time.get_ticks_msec() + (seconds + 30) * 1000
	var hung := false
	while OS.is_process_running(pid):
		_drain_exit_probe(pipes, bytes)
		if Time.get_ticks_msec() > deadline:
			OS.kill(pid)
			hung = true
			break
		await get_tree().create_timer(0.1).timeout
	# Once more after it exits: what it wrote between the last pass and its exit is still in
	# the pipe, and the leak report is always the last thing it writes.
	_drain_exit_probe(pipes, bytes)

	# OS.kill has already reaped it, and asking for the exit code of a reaped pid is an error.
	var code := -1 if hung else OS.get_process_exit_code(pid)
	if wrapped and code == 124:
		hung = true
	return [code, bytes[0].get_string_from_utf8(), bytes[1].get_string_from_utf8(), hung, seconds]


func _drain_exit_probe(pipes: Array[FileAccess], bytes: Array[PackedByteArray]) -> void:
	for i in pipes.size():
		while true:
			var chunk := pipes[i].get_buffer(65536)
			if chunk.is_empty():
				break
			bytes[i].append_array(chunk)


func _test_exits_clean(probe: Array) -> void:
	_begin()
	print("")
	print("exiting clean, as a second process saw it")

	var code: int = probe[0]
	var stdout: String = probe[1]
	var stderr: String = probe[2]
	var hung: bool = probe[3]
	var seconds: int = probe[4]
	# Leak lines are the engine's, on stderr; both streams are searched and shown apart because
	# their interleaving is lost, and where a hung copy got to is the end of its stdout.
	var text := stdout + "\n" + stderr
	var tail := "its last lines:\n%s\nand the last on stderr:\n%s" % [
		_last_lines(stdout, 15), _last_lines(stderr, 10)
	]

	# A copy that was killed never reached its exit, so neither of the last two was seen, and
	# passing them on an absence of lines would be passing them blind.
	var passes_detail := ""
	if hung:
		passes_detail = ("still running after %d s, so it was killed — a scene that failed to "
			+ "parse, or a thread still blocked when it quit; %s") % [seconds, tail]
	elif code != 0:
		passes_detail = "exit %d; %s" % [code, tail]
	_check(not hung and code == 0, "this suite, run again in a fresh process, passes",
		passes_detail)
	_check(not hung and not text.contains("leaked at exit"), "and leaves no object alive at exit",
		"it was killed before it reached its exit" if hung else _line_with(text, "leaked at exit"))
	_check(not hung and not text.contains("still in use at exit"), "and no resource",
		"it was killed before it reached its exit" if hung else _line_with(text, "still in use at exit"))
	_end()


func _line_with(text: String, needle: String) -> String:
	for line in text.split("\n"):
		if line.contains(needle):
			return line.strip_edges()
	return ""


func _last_lines(text: String, count: int) -> String:
	var lines := text.strip_edges().split("\n")
	return "\n".join(lines.slice(maxi(0, lines.size() - count)))


## A document stored before the part ids were renamed still loads: old ids read as the new ones,
## and the schema keeps them through the avatar service's conform.
func _check_old_part_ids(site_avatars: Variant) -> void:
	var stored := GSAvatar.make(&"arena_stock")
	stored.set_part(&"body", &"arena_body_kenney_c")
	stored.set_part(&"head", &"arena_head_round")
	stored.set_part(&"crest", &"arena_crest_fin")
	var round_trip := GSAvatar.from_dict(stored.to_dict())
	var kept: GSAvatar = round_trip.value if round_trip.ok else null
	var conform_changes: Variant = site_avatars.schema().conform(kept, null) if kept != null else null
	var read_back: GSAvatar = site_avatars.migrated(kept) if kept != null else null
	var old_crest: Node3D = site_avatars.crest_of(kept) if kept != null else null
	var crest_read := old_crest != null
	if old_crest != null:
		old_crest.free()
	_check(
		read_back != null and conform_changes != null and conform_changes.ok and conform_changes.value.is_empty()
			and read_back.part_in(&"body") == &"fc_body_kenney_c" and read_back.part_in(&"head") == &"fc_head_round"
			and read_back.part_in(&"crest") == &"fc_crest_fin" and kept.part_in(&"body") == &"arena_body_kenney_c"
			and site_avatars.schema().validate(read_back).ok
			and site_avatars.migrated(read_back) == read_back and site_avatars.current_id(&"fc_head_boxy") == &"fc_head_boxy"
			and site_avatars.current_id(&"arena_head_nonesuch") == &"arena_head_nonesuch"
			and crest_read,
		"an avatar stored with the old arena_* part ids still loads: read as fc_*, kept by conform, the stored copy untouched",
		str(read_back.to_dict()) if read_back != null else "null"
	)


## Prod spam (v0.1.118): the scene freed the game while the module still ticked, and `game.tick_rate` was read on a freed object every physics frame.
func _test_freed_game_tick() -> void:
	_begin()
	print("")
	print("a tick after the game is freed")

	var module := _server.modules.get_module("arena") as FcModule
	if not _check(module != null, "the module is loaded"):
		return

	_game.free()
	_game = null
	# `free()` (not queued) leaves module.game a dangling reference: only the validity guard protects the tick.
	module._physics_process(1.0 / 64.0)
	module._server_frame(1.0 / 64.0)
	_check(true, "a tick on a freed game returns without a script error")
	_end()


## A ban is filed under the account and asked for by the account. A seat number is handed out again from 1 at
## every start, so a stored ban on one would turn away a stranger.
func _check_ban_follows_the_account() -> void:
	var services: Object = _server.modules.get_module("arena").get("services")
	var moderation: GSModerationManager = services.get("moderation")
	var seat := GSClientSession.new(1, 1)
	seat.identity = _Account.new()
	for uid: String in ["1", "suite:banned"]:
		var ban: GSResult = await moderation.issue(GSPunishment.Kind.BAN, GSPunishmentSubject.for_uid(uid), "testing", "suite", 3600)
		var admitted: GSResult = services.call("check_admission", seat)
		_check(ban.ok and admitted.ok == (uid == "1"), "a ban on %s is about that account" % uid)
		if ban.ok:
			await moderation.revoke((ban.value as GSPunishment).id, "suite", "over")


## `sv_tickrate` on a running server applies at once: the game, the engine and the cvar, with no map change.
func _test_live_tickrate() -> void:
	var was := _game.tick_rate
	var set_100 := _server.console.set_cvar("sv_tickrate", "100")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(set_100.ok and _game.tick_rate == 100 and Engine.physics_ticks_per_second == 100, "sv_tickrate 100 applies while running", "%d / %d" % [_game.tick_rate, Engine.physics_ticks_per_second])
	_check(_server.config.tickrate == 100 and _server.pending_tickrate() < 0, "and nothing is left waiting for a map change")
	_check(not _server.console.set_cvar("sv_tickrate", "200").ok, "a rate outside 20-128 is refused")
	var _back := _server.console.set_cvar("sv_tickrate", str(was))
	await get_tree().process_frame
	await get_tree().process_frame
	var _retier := _server.console.set_cvar("sv_retier", "1")

extends "fc_server_suite.gd"

const FcTestPorts := preload("test_ports.gd")
const FcSimPool := preload("../game/fc_sim_pool.gd")

## Fatal Contact's console names on a real dedicated server: the game's own are `fc_*`, the map
## change is gs-map's `map`, and an old `arena_*` name is only a hidden shim that says loudly
## what it was renamed to and then does it. Run `headless_console_names`.

var PORT := FcTestPorts.free_port()
const SERVER_DIR := "user://fc_console_names"
const TICK_RATE := 64

const SECTIONS := 5
const CHECKS := 23


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: console names on a dedicated server")
	GSPaths.remove_tree(SERVER_DIR)

	if await _boot_server("fc console names", PORT, SERVER_DIR, TICK_RATE):
		_test_new_names()
		_test_no_old_names_listed()
		_test_old_names_forward()
		_test_sim_pool_cvars()
		_test_dismemberment_switch()

	_teardown()
	GSPaths.remove_tree(SERVER_DIR)
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _test_new_names() -> void:
	_section("the new names")
	var console := _server.console
	var map_cmd := console.find_command("map")
	_check(map_cmd != null, "`map` is a known command (gs-map's map change)")
	_check(map_cmd != null and map_cmd.permission == GSAdminFlags.CHANGEMAP, "and it needs the changemap flag",
		map_cmd.permission if map_cmd != null else "")
	_check(console.find_command("maps") != null, "`maps` is a known command")
	_check(console.find_command("fc_maps") != null, "`fc_maps` (the listing that credits authors) is a known command")
	_check(console.find_cvar("fc_scorelimit") != null and console.find_cvar("fc_timelimit") != null,
		"fc_scorelimit and fc_timelimit are cvars")
	var collision := console.find_cvar("mp_playercollision")
	_check(collision != null and collision.get_string() == "enemy" and console.find_cvar("mp_teamblock") != null,
		"a dedicated server has the block rules: team mates pass, enemies stop")
	_done()


func _test_no_old_names_listed() -> void:
	_section("no arena_ name is listed")
	var console := _server.console
	var listed := PackedStringArray()
	var shims := 0
	for n: String in console.cvar_names():
		if n.begins_with("arena_"):
			listed.append(n)
	for n: String in console.command_names():
		if not n.begins_with("arena_"):
			continue
		var cmd := console.find_command(n)
		if cmd.hidden and cmd.description.begins_with("Renamed: use "):
			shims += 1
		else:
			listed.append(n)
	_check(listed.is_empty(), "no cvar or listed command starts with arena_", ", ".join(listed))
	_check(shims > 50, "the old names are hidden shims (%d)" % shims)
	_done()


func _test_old_names_forward() -> void:
	_section("an old name says what it became, then does it")
	var console := _server.console
	_replies.clear()
	var ctx := GSCmdContext.console("", PackedStringArray())
	ctx.reply_sink = func(text: String) -> void: _replies.append(text)
	var _r := console.execute("arena_scorelimit 30", ctx)
	_check(console.find_cvar("fc_scorelimit").get_int() == 30, "arena_scorelimit 30 sets fc_scorelimit",
		console.find_cvar("fc_scorelimit").get_string())
	_check("\n".join(_replies).contains("arena_scorelimit was renamed to fc_scorelimit"),
		"and the reply names the new name", "\n".join(_replies))

	var old_map := console.find_command("arena_map")
	_check(old_map != null and old_map.description == "Renamed: use map", "arena_map points at gs-map's map")
	var old_report := console.find_command("arena_stats_report")
	_check(old_report != null and old_report.description == "Renamed: use stats_report",
		"arena_stats_report points at stats_report, and is no silent alias")
	_check(console.find_cvar("arena_stats_report") == null and console.find_cvar("fc_stats_report") == null,
		"no stats_report alias cvar is left")
	_done()


func _test_sim_pool_cvars() -> void:
	_section("gs-sim's pool cvars: 0 is auto, a library without GSSimPool is left alone")
	var console := _server.console
	var threads := console.find_cvar("sv_native_pool_threads")
	var spin := console.find_cvar("sv_native_pool_spin_usec")
	_check(threads != null and spin != null, "sv_native_pool_threads and sv_native_pool_spin_usec exist")
	_check(threads.get_int() == 0 and spin.get_int() == 0, "both default to 0 (every core, sleep at once)")
	threads.force_set("3")
	spin.force_set("50")
	_check(FcSimPool.threads == 3 and FcSimPool.spin_usec == 50, "the cvars set the pool's values")
	if FcSimPool.available():
		var pool: Object = ClassDB.instantiate(FcSimPool.CLASS)
		_check(int(pool.call(&"max_threads")) == 3, "and the library's cap follows", str(pool.call(&"max_threads")))
	else:
		_check(not FcSimPool.apply(), "without GSSimPool, apply does nothing and does not fail")
	threads.force_set("0")
	spin.force_set("0")
	_check(FcSimPool.threads == 0 and FcSimPool.spin_usec == 0, "0 puts both back to auto")
	_done()


func _test_dismemberment_switch() -> void:
	_section("dismemberment: on by default, the start menu's toggle turns it off and leaves ragdolls on")
	var option := {}
	for spec: Dictionary in JSON.parse_string(FileAccess.get_file_as_string("res://game/start.json"))["options"]:
		if spec["key"] == "fc_break":
			option = spec
	_check(str(option.get("type")) == "bool" and option.get("default") == true, "the start menu offers it, on by default", str(option))
	_check(_game.break_rules().mode == GSPlayerBreakRules.Mode.LIMBS, "a server breaks bodies by default")
	# What the menu does with an unticked box.
	var menu: GDScript = load("res://addons/gs_menu/launch/gs_native_choice.gd")
	menu.apply(_server.console, {"fc_break": false})
	var rules := _game.break_rules()
	_check(rules.mode == GSPlayerBreakRules.Mode.NONE and not rules.breaks(true, true), "off: not even a headshot takes a part")
	_check(_game.ragdoll_rules.enabled, "and ragdolls stay on")
	menu.apply(_server.console, {"fc_break": true})
	_done()

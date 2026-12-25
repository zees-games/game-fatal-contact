extends "fc_server_suite.gd"

## Solo through the real sim-host child process: the player who started it edits the map, a restart still has the point,
## the export file brings it to a dedicated server, and a peer without the child's secret may edit nothing.

const FcConfig := preload("../game/fc_config.gd")
const FcMapEdit := preload("../game/fc_map_edit.gd")
const FcSimHost := preload("../game/fc_sim_host.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const FcTestPorts := preload("test_ports.gd")
const FcMapLayer := preload("../game/fc_map_layer.gd")

const SECTIONS := 4
const CHECKS := 29
## More with gs-vehicle and fc-vehicles linked: a pad placed in the editor reaches the servers.
const PAD_CHECKS := 4
const MAP := "dm_pit"
const ROOT := "user://fc_solo_edit_test"
const LAYER := "user://map_layers/" + MAP + ".json"
const SAVED := "user://cfg/server/game/arena/%s/" + MAP + "." + GSProfileSet.EXTENSION

var _client: Node = null
## What this machine had saved for [constant MAP] before the run, put back at the end: path -> bytes.
var _kept := {}
var _placed := ""
var _zip := ""
var _pads_on := false


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var _scratch := FcPresentation.use_scratch_settings("headless_solo_edit")
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: editing in hosted solo")
	if not GSGameMapEditMode.available():
		print("gs-workbench is not linked: skipped")
		get_tree().quit(0)
		return
	_keep_saved()
	_wipe(ROOT)
	FcSimHost.forced = 1
	FcSimHost.ask_quiet = "2"
	FcSimHost.ask_map = MAP
	FcSimHost.server_log = "user://logs/sim_server_solo_edit.log"
	await _solo_places_a_point()
	FcSimHost.ask_cvars = PackedStringArray(["fc_vehicles=1"])
	await _solo_restarted()
	FcSimHost.ask_cvars = PackedStringArray()
	await _other_peer()
	await _dedicated_import()
	_drop_saved()
	if FileAccess.file_exists(LAYER):
		var _gone := DirAccess.remove_absolute(LAYER)
	_restore_saved()
	_wipe(ROOT)
	_report_sections(_entered, _completed, SECTIONS, CHECKS + (PAD_CHECKS if _pads_on else 0))


## A solo client over its own server process. Null (checked) when it did not build.
func _start_solo(what: String, tampered := false) -> Node:
	var client := (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("offline_bots", 0)
	client.set("mouse_capture_override", true)
	FcSimHost.hold_joined_sec = 1.0 if tampered else 0.0
	add_child(client)
	if tampered:
		# Another process on this machine can reach the port but never sees the secret: the same join with a wrong one.
		var joined := await _until(func() -> bool:
			var h := client.get_node_or_null("SimHost") as FcSimHost
			return h != null and h.link != null and h.link.is_playing(), FcSimHost.BOOT_LIMIT_SEC + FcSimHost.JOIN_LIMIT_SEC)
		if joined:
			(client.get_node("SimHost") as FcSimHost).proof = "00".repeat(32)
	var built := await _until(func() -> bool: return client.get("game") != null and client.get("_workbench") != null,
		FcSimHost.BOOT_LIMIT_SEC + FcSimHost.JOIN_LIMIT_SEC + 60.0)
	var host := client.get("_sim_host") as FcSimHost
	_check(built and host != null and host.up, what)
	if built and host != null:
		return client
	client.queue_free()
	return null


## Ends [param client] and waits until its server process is gone.
func _stop_solo(client: Node) -> void:
	var pid := int((client.get("_sim_host") as FcSimHost).get("_pid"))
	client.queue_free()
	var gone := await _until(func() -> bool: return not OS.is_process_running(pid), 20.0)
	_check(gone, "the server process ends with the client")


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())


## Sends [param req] to the server process and waits for its answer; {} when none came.
func _ask(remote: GSGameWorkbenchRemoteClient, req: Dictionary) -> Dictionary:
	var got := {}
	var take := func(seq: int, reply: Dictionary) -> void: got[seq] = reply
	var _c := remote.replied.connect(take)
	var seq := remote.request(req)
	var _answered := await _until(func() -> bool: return got.has(seq), 10.0)
	remote.replied.disconnect(take)
	return got.get(seq, {})


static func _has_site(game: FcGame, id: String) -> bool:
	for site: GSSpawnSite in game.player_stack.spawns.sites():
		if String(site.id) == id:
			return true
	return false


func _saved_in_child(remote: GSGameWorkbenchRemoteClient) -> String:
	return JSON.stringify(await _ask(remote, {"op": "get", "kind": GSSpawnOverrides.KIND, "id": MAP}))


func _solo_places_a_point() -> void:
	_section("solo: the player who started the server edits its map")
	_client = await _start_solo("the client joined its own server process")
	if _client == null:
		return
	var remote := _client.get("_workbench_remote") as GSGameWorkbenchRemoteClient
	var wb := _client.get("_workbench") as GSGameWorkbench
	var mode := _client.get("_map_edit") as GSGameMapEditMode
	var game := _client.get("game") as FcGame
	_check(await _until(func() -> bool: return remote.owner, 20.0), "the server took the proof")
	_check(mode != null and mode.may_edit(), "the map editor may edit", mode.refuse_reason() if mode != null else "no editor")
	wb.toggle()
	_check(wb.is_open(), "; opens the workbench")
	wb.toggle()
	_check(not wb.is_open(), "; closes it")
	var cam := Camera3D.new()
	game.add_child(cam)
	cam.global_position = game.player_stack.spawns.sites()[0].position + Vector3(2.5, 3.0, 0.0)
	mode.camera_fn = func() -> Camera3D: return cam
	var before := game.player_stack.spawns.sites().size()
	var opened := mode.toggle().ok and mode.is_active() and mode.editor != null
	_check(opened, "F9 opens the map editor")
	if not opened:
		await _stop_solo(_client)
		return
	_placed = str(mode.editor.call("click", cam.global_position, Vector3.DOWN))
	_check(_placed != "", "a click places a spawn")
	_check(game.player_stack.spawns.sites().size() == before + 1, "the running match has it at once")
	await _place_pad(mode, cam.global_position)
	var _closed := mode.toggle()
	var in_child := await _saved_in_child(remote)
	_check(_placed != "" and in_child.contains(_placed), "the server process has it too", in_child.left(200))
	_check(FileAccess.get_file_as_string(SAVED % GSSpawnOverrides.KIND).contains(_placed), "and it is saved")
	if _pads_on:
		_check(await _until(func() -> bool: return FileAccess.get_file_as_string(LAYER).contains(FcMapLayer.PADS_ID), 15.0), "the server process saved the pad in its map layer")
	await _stop_solo(_client)
	_done()


## A vehicle pad through the editor's Vehicles tab, where the addons for it are linked. The built-in map has no
## world document, where the tab refuses to place one: the list then goes out through the tab's own signal.
func _place_pad(mode: GSGameMapEditMode, from: Vector3) -> void:
	var pads := mode.find_provider("vehicle_pads")
	var why := "no vehicle addons here" if pads == null else str(pads.call("refuse_reason"))
	_pads_on = pads != null and (why.is_empty() or why.contains("world document"))
	if not _pads_on:
		print("  vehicle pads: %s, not checked" % why)
		return
	# The pad goes into the layer the server sends, which arrives some time after the join.
	var layers := FcMapLayer.script()
	_check(layers != null and await _until(func() -> bool: return layers.call(&"current", MAP) != null, 15.0), "the client holds the server's map layer")
	var at := from + Vector3(0.0, -3.0, 0.0)
	if why.is_empty():
		_check(str(pads.call("create", "tank", at, Vector3.FORWARD)) != "", "the Vehicles tab places a pad")
	else:
		pads.emit_signal("applied", [{"id": "solo-pad", "vehicle": "tank", "pos": [at.x, at.y, at.z], "yaw": 0.0, "team": "", "enabled": true}])
		_check(true, "the Vehicles tab applies a pad")


func _solo_restarted() -> void:
	_section("solo restarted: the point is still there, and exports to one file")
	_client = await _start_solo("a second start joins a new server process")
	if _client == null:
		return
	var remote := _client.get("_workbench_remote") as GSGameWorkbenchRemoteClient
	var _owned := await _until(func() -> bool: return remote.owner, 20.0)
	_check(_has_site(_client.get("game") as FcGame, _placed), "the match still has the point")
	var in_child := await _saved_in_child(remote)
	_check(_placed != "" and in_child.contains(_placed), "the new server process read it from its files", in_child.left(200))
	if _pads_on:
		var game := _client.get("game") as FcGame
		_check(await _until(func() -> bool: return game.vehicles != null and not (game.vehicles.get("mirrors") as Dictionary).is_empty(), 20.0), "the new server process spawns a vehicle on the editor's pad")
	var out: Variant = (_client.get("_workbench") as GSGameWorkbench).console_command(PackedStringArray(["export"]))
	if out is PackedStringArray:
		for line: String in out:
			if line.begins_with("zip: "):
				_zip = line.trim_prefix("zip: ")
	_check(FileAccess.file_exists(_zip), "`workbench export` writes one zip", str(out))
	await _stop_solo(_client)
	_done()


func _other_peer() -> void:
	_section("a peer without the secret may edit nothing")
	_client = await _start_solo("it joins like any player", true)
	if _client == null:
		return
	var remote := _client.get("_workbench_remote") as GSGameWorkbenchRemoteClient
	var mode := _client.get("_map_edit") as GSGameMapEditMode
	var file := SAVED % GSSpawnOverrides.KIND
	var was := FileAccess.get_file_as_string(file)
	var answer := await _ask(remote, {"op": "set", "kind": GSSpawnOverrides.KIND, "id": MAP, "key": "mode", "value": "replace"})
	_check(not answer.is_empty() and not bool(answer.get("ok", true)), "a forged edit is refused by the server", JSON.stringify(answer).left(200))
	answer = await _ask(remote, {"op": "save", "kind": GSSpawnOverrides.KIND, "id": MAP})
	_check(not answer.is_empty() and not bool(answer.get("ok", true)), "and a forged save", JSON.stringify(answer).left(200))
	# Both answers came after the access answer (one ordered channel), so "not yet told" cannot pass for "refused".
	_check(not remote.allowed and not remote.owner, "it holds no workbench flag")
	_check(mode != null and not mode.may_edit() and not mode.toggle().ok, "F9 opens nothing for it")
	_check(FileAccess.get_file_as_string(file) == was, "the saved file is unchanged")
	await _stop_solo(_client)
	_done()


func _before_module() -> void:
	add_child(FcMapEdit.server_workbench(_game, FcConfig.make_binder(FcConfig.new(), ROOT + "/arena.json")))


func _dedicated_import() -> void:
	_section("a dedicated server imports the file")
	# The export file is all that travels.
	_drop_saved()
	var booted := await _boot_server("solo edit import", FcTestPorts.free_port(), ROOT, 30, FcMap.dm_pit())
	_check(booted and _game.workbench != null and _game.workbench.api != null, "a dedicated server with its workbench")
	if not booted or _game.workbench == null or _game.workbench.api == null:
		_teardown()
		return
	_check(str(_game.workbench.remote_server.owner_proof) == "", "it accepts no host proof")
	(_game.workbench.api.get("runtime") as GSProfileRuntime).save_root = ROOT
	_check(not _has_site(_game, _placed), "it does not have the point yet")
	if _pads_on:
		_game.vehicles_on = true
		_game.sync_vehicles()
		_check(await _until(func() -> bool: return _game.vehicles != null and _game.vehicles.get("spawner") != null and not (_game.vehicles.call("all_vehicles") as Array).is_empty(), 20.0), "a dedicated server with that layer file spawns it too")
	_cmd("workbench import " + _zip)
	await get_tree().process_frame
	_check(_placed != "" and _has_site(_game, _placed), "`workbench import` puts it in the running match")
	var saved := FileAccess.get_file_as_string((SAVED % GSSpawnOverrides.KIND).replace("user://cfg", ROOT))
	_check(_placed != "" and saved.contains(_placed), "and saves it for the next start", saved.left(200))
	_teardown()
	_done()


func _keep_saved() -> void:
	for kind: String in [GSSpawnOverrides.KIND, GSWeaponSpawnOverrides.KIND]:
		var path := SAVED % kind
		if FileAccess.file_exists(path):
			_kept[path] = FileAccess.get_file_as_bytes(path)
	_drop_saved()
	if FileAccess.file_exists(LAYER):
		_kept[LAYER] = FileAccess.get_file_as_bytes(LAYER)
		var _gone := DirAccess.remove_absolute(LAYER)


func _drop_saved() -> void:
	for kind: String in [GSSpawnOverrides.KIND, GSWeaponSpawnOverrides.KIND]:
		if FileAccess.file_exists(SAVED % kind):
			var _gone := DirAccess.remove_absolute(SAVED % kind)


func _restore_saved() -> void:
	for path: String in _kept:
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			var _stored := f.store_buffer(_kept[path])


func _wipe(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for name in DirAccess.get_files_at(dir):
		var _file := DirAccess.remove_absolute(dir.path_join(name))
	for name in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(name))
	var _dir := DirAccess.remove_absolute(dir)

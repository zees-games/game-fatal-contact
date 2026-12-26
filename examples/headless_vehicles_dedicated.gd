extends "headless_hitreg_dedicated.gd"

## A dedicated server process with `fc_vehicles 1` and a real client over the socket: the client gets into a tank, drives,
## fires from both seats, gets out, gets back in, dies in the seat, respawns and takes the tank again. Every check reads
## what the server replicated to the client. The map is a scaled-up local copy of the local-map fixture with one spawn, with one tank pad that
## the map editor's own provider placed, saved and read back.

const FcEvents := preload("../game/fc_events.gd")
const FcMaps := preload("../game/fc_maps.gd")

const FIXTURE := "user://maps/fcvehded"
const FIXTURE_ID := "fcvehded_local"
const SOURCE := "res://examples/local_maps/fixture"
const PADS_PROVIDER := "res://addons/gs_game/runtime/gs_game_map_edit_vehicle_pads.gd"
## How much the fixture's 9.75 m room is scaled up.
const SCALE := 20.0
## Metres from the spawn to the pad: clear of the tank's hull, inside its boarding reach.
const PAD_OFF := 3.8
## Seconds the emptied tank stands away from its pad before the server puts it back.
const ABANDON_SEC := 8.0
## Seconds after the join by which the warm-up and countdown are over.
const ROUND_START_SEC := 15.0


func _suite() -> String:
	return "headless_vehicles_dedicated"


func _server_cvars() -> PackedStringArray:
	return PackedStringArray(["fc_vehicles=1", "fc_bot_vehicle_drive=0", "fc_bot_vehicle_ride=0",
			# A lone client is otherwise held in warm-up, where the dead are not respawned.
			"fc_minplayers=1", "fc_warmup=3",
			# Respawning is at once by default, and then no snapshot ever shows the client dead.
			"fc_respawn_delay_sec=3"])


func _run() -> void:
	print("game-fatal-contact: vehicles on a dedicated server with a real client")
	FcSimHost.server_log = "user://logs/sim_server_%s.log" % _suite()
	FcSimHost.ask_cvars = _server_cvars()
	FcSimHost.ask_map = FIXTURE_ID
	for act in [FcBindings.FIRE, FcBindings.AIM, FcBindings.VEHICLE, FcBindings.VEHICLE_SEAT]:
		if not InputMap.has_action(act):
			InputMap.add_action(act)
	if _fixture():
		await _play()
	await _end()


## The local map both processes load, and its pad through the editor provider. The map is the committed local-map fixture
## with its collision scaled up to a floor a tank can drive on: converted worlds are not on every test box.
func _fixture() -> bool:
	DirAccess.make_dir_recursive_absolute(FIXTURE)
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(SOURCE + ".json"))
	var stored := FileAccess.get_file_as_bytes(SOURCE + ".bin")
	_check(doc is Dictionary and not stored.is_empty(), "the local-map fixture is here to copy")
	if not doc is Dictionary or stored.is_empty():
		return false
	var data := stored.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	for hull: Dictionary in doc["hulls"]:
		for i in int(hull["point_count"]) * 3:
			_scale_float(data, int(hull["point_offset"]) + i * 4)
		for i in int(hull["plane_count"]):
			_scale_float(data, int(hull["plane_offset"]) + i * 16 + 12)
	var packed := data.compress(FileAccess.COMPRESSION_GZIP)
	var bin := FileAccess.open(FIXTURE + "/fcvehded.bin", FileAccess.WRITE)
	bin.store_buffer(packed)
	bin.close()
	var hasher := HashingContext.new()
	hasher.start(HashingContext.HASH_SHA256)
	hasher.update(packed)
	doc["bin"].merge({"file": "fcvehded.bin", "bytes": data.size(), "stored_bytes": packed.size(),
			"sha256": hasher.finish().hex_encode()}, true)
	var spawn := {"at": [40.0, 6.3, -40.0], "yaw": 0.0, "team": "any"}
	doc["spawns"] = [spawn]
	var path := FIXTURE + "/fcvehded.json"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(doc))
	file.close()
	DirAccess.remove_absolute(FIXTURE + "/fcvehded.pads.json")

	var script: GDScript = load(PADS_PROVIDER)
	var vehicles := func() -> Dictionary: return {"tank": "Tank", "humvee": "Humvee"}
	var editor: RefCounted = script.new(func() -> String: return path, vehicles, func() -> bool: return true)
	editor.attach({})
	var at: Array = spawn["at"]
	var id: String = editor.create("tank", Vector3(at[0] + PAD_OFF, at[1] + 0.3, at[2]), Vector3.FORWARD)
	editor.set_property(id, "team", "2")
	editor.set_property(id, "team", "")
	editor.set_property(id, "respawn_sec", 7.0)
	editor.set_property(id, "abandon_sec", ABANDON_SEC)
	var error: String = editor.save()
	_check(id != "" and error == "", "the map editor places a tank pad and saves it", error)
	var again: RefCounted = script.new(func() -> String: return path, vehicles, func() -> bool: return true)
	again.attach({})
	var held := {}
	for one: Dictionary in again.properties(id):
		held[one["key"]] = one["value"]
	_check(str(held.get("vehicle")) == "tank" and str(held.get("team")) == "" and float(held.get("respawn_sec", 0)) == 7.0
			and float(held.get("abandon_sec", 0)) == ABANDON_SEC and bool(held.get("enabled", false)),
			"a second editor reads the pad back with every setting", str(held))
	return error == ""


static func _scale_float(data: PackedByteArray, offset: int) -> void:
	data.encode_float(offset, data.decode_float(offset) * SCALE)


func _play() -> void:
	if not await _start_client():
		return
	var limit := FcSimHost.BOOT_LIMIT_SEC + FcSimHost.JOIN_LIMIT_SEC + 60.0
	var ready_now := await _until(func() -> bool:
		var p: Object = _client.get("player")
		return p != null and bool(p.call("is_alive")) and _client.get("game").get("vehicles") != null, limit)
	_check(ready_now, "the client joins, spawns and has the server's vehicles rules")
	if not ready_now:
		return
	var parked := await _until(func() -> bool: return _tank() != null and _tank().node != null, 30.0)
	_check(parked, "the pad's tank is replicated to the client")
	if not parked:
		return

	# The round that starts after the warm-up places everybody again; wait it out before boarding.
	await get_tree().create_timer(ROUND_START_SEC).timeout
	_check(await _enter(), "enter: the server seats the client")
	if not _seated():
		return
	await _drive()
	await _shoot("the driver's gun")
	var seat := _seat_id()
	_ask(1)
	_check(await _until(func() -> bool: return _seated() and _seat_id() != seat, 15.0), "change seat: to the gunner")
	await _shoot("the gunner's gun")

	# Getting out is refused above the exit speed, and the tank coasts after a drive.
	await _settle()
	_ask(0)
	var out := await _until(func() -> bool: return not _seated() and _tank() != null and _tank().occupants.is_empty(), 15.0)
	var me: FcPlayer = _client.get("player")
	_check(out and me.is_alive() and me.global_position.distance_to(_tank().position()) < 8.0, "exit: alive on foot beside the tank",
			"out=%s alive=%s %.1f m seated=%s occupants=%s" % [out, me.is_alive(), me.global_position.distance_to(_tank().position()),
			_seated(), _tank().occupants])
	_check(await _enter(), "enter again")

	# Driven away from its pad, at (43.8, -40); only the pad brings it back there.
	var pad := Vector2(40.0 + PAD_OFF, -40.0)
	var left_at: Vector3 = _tank().position()
	_client.get("link").send_chat("!kill", false)
	_check(await _until(func() -> bool: return not (_client.get("player") as FcPlayer).is_alive(), 20.0), "die in the seat")
	_check(await _until(func() -> bool: return not _seated() and _tank() != null and _tank().occupants.is_empty(), 15.0),
			"death empties the seat")
	_check(await _until(func() -> bool: return (_client.get("player") as FcPlayer).is_alive(), 60.0), "respawn")
	_check(not _seated(), "respawn is on foot")
	# The tank is away from its pad and empty, so the pad takes it back after abandon_sec and puts one out again.
	var back := await _until(func() -> bool:
		var v: Object = _tank()
		return v != null and v.node != null and Vector2(v.position().x, v.position().z).distance_to(pad) < 1.5 \
				and _client.get("game").vehicles.in_reach(_client.get("player"), v), ABANDON_SEC + 40.0)
	var away := Vector2(left_at.x, left_at.z).distance_to(pad)
	_check(away > 5.0 and back, "the pad puts the tank back after the settings' abandon time",
			"left %.1f m from the pad, now %s" % [away, "none" if _tank() == null else str(_tank().position())])
	_check(back and await _enter(), "enter after respawn")

	var log_text := FileAccess.get_file_as_string(FcSimHost.server_log)
	for line: String in log_text.split("\n"):
		for word: String in ["kill", "spawn", "match", "vehicle"]:
			if line.containsn(word):
				print("SERVER ", line.left(260))
				break
	_check(log_text != "" and not log_text.contains("SCRIPT ERROR") and not log_text.contains("Parse Error"), "the server log has no script errors")


## A server this client did not start, with no bots: the client finds its link and joins it as any dedicated server.
func _start_client() -> bool:
	FcSimHost.forced = 0
	_host = FcSimHost.new()
	_host.name = "DedicatedServer"
	add_child(_host)
	var started: GSResult = await _host.start(0)
	_check(started.ok, "the dedicated server process boots and the link joins it", str(started.error) if not started.ok else str(started.value))
	if not started.ok:
		return false
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("mouse_capture_override", true)
	add_child(_client)
	# A joined client lists no local maps of its own; this one has the fixture the server names.
	FcMaps.list_local = true
	var platform: Object = _client.get("platform")
	_check(platform != null and not bool(platform.get("offline")) and not bool(platform.get("local_link")), "the client joined online")
	return true


func _tank() -> Object:
	for v: Object in _client.get("game").vehicles.all_vehicles():
		if v.def.id == &"tank" and v.is_alive():
			return v
	return null


func _seated() -> bool:
	return _client.get("game").vehicles.seated.has(_client.get("player").player_id)


func _seat_id() -> StringName:
	return _client.get("game").vehicles.seated.get(_client.get("player").player_id, {}).get("seat", &"")


func _ask(action: int) -> void:
	_client.get("bridge").send_request(FcEvents.Ask.VEHICLE, PackedByteArray([action]))


func _enter() -> bool:
	_ask(0)
	return await _until(func() -> bool: return _seated(), 15.0)


## Waits until the tank stops moving, at most 30 s.
func _settle() -> void:
	for i in 60:
		var was: Vector3 = _tank().position()
		await get_tree().create_timer(0.5).timeout
		if _tank().position().distance_to(was) < 0.2:
			return


func _drive() -> void:
	var from: Vector3 = _tank().position()
	var moved := false
	for action: StringName in [&"gs_fps_forward", &"gs_fps_back"]:
		Input.action_press(action)
		moved = await _until(func() -> bool: return _tank() != null and _tank().position().distance_to(from) > 6.0, 20.0)
		Input.action_release(action)
		if moved:
			break
	_check(moved and _seated(), "drive: the tank moves under the client's keys", "%.1f m" % _tank().position().distance_to(from))


func _rounds() -> int:
	var vehicle: Object = _tank()
	var mounts: Object = _client.get("game").vehicles.mounts.get(vehicle.instance_id)
	var total := 0
	if mounts != null:
		for mount: Dictionary in vehicle.def.meta.get("mounts", []):
			total += mounts.ammo(StringName(str(mount.get("id", ""))))
	return total


func _shoot(what: String) -> void:
	var before := _rounds()
	Input.action_press(FcBindings.FIRE)
	var fired := await _until(func() -> bool: return _rounds() < before, 15.0)
	Input.action_release(FcBindings.FIRE)
	_check(fired, "shoot: %s uses a round on the server" % what, "%d -> %d" % [before, _rounds()])


func _end() -> void:
	for name_in in ["fcvehded.json", "fcvehded.bin", "fcvehded.pads.json"]:
		DirAccess.remove_absolute(FIXTURE + "/" + name_in)
	DirAccess.remove_absolute(FIXTURE)
	await super()

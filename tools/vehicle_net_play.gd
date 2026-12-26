extends Node

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcModule := preload("../game/fc_module.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const FcBindings := preload("../game/fc_bindings.gd")
const LoopbackServer := preload("loopback_server.gd")

## The helicopter's door gunner over a real network: a dedicated server (this script with `--role server`), two
## connected crew players (`--role crew`, a pilot and a gunner) that the server seats, and the real client (fc.tscn)
## looking on from the door side. The client must see the gunner in the craft and shoot them out of it.
## Frames go to screenshots/vehicle_net/; exit 1 on a failed check.
## `xvfb-run -a godot --path . res://tools/vehicle_net_play.tscn [-- --map dm_box]`

const PORT := 27194
const OUT := "res://screenshots/vehicle_net"

var _role := "client"
var _map := "dm_box"
var _name := "Looker"
var _client: Node = null
var _children: Array[int] = []
var _failed := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i in range(args.size() - 1):
		match args[i]:
			"--role": _role = args[i + 1]
			"--map": _map = args[i + 1]
			"--name": _name = args[i + 1]
	GSLog.set_level(GSLog.Level.WARN)
	var _scratch := FcPresentation.use_scratch_settings("vehicle_net_" + _role + _name)
	match _role:
		"server": _serve.call_deferred()
		"crew": _crew.call_deferred()
		_: _run.call_deferred()


func _serve() -> void:
	var game := FcGame.new()
	game.name = "Game"
	game.headless = true
	game.register_service = true
	game.vehicles_on = true
	add_child(game)
	var map: FcMap = FcMap.by_id(StringName(_map))
	var set_up := game.setup(map if map != null else FcMap.dm_box())
	if not set_up.ok:
		printerr("vehicle_net server setup: ", set_up.error)
	var data := "user://vehicle_net"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(data))
	var server := await LoopbackServer.boot(self, LoopbackServer.config("vehicle net", PORT, data, "warn"), "vehicle_net server")
	if server == null:
		get_tree().quit(1)
		return
	var module := server.modules.get_module("arena") as FcModule
	var g: FcGame = module.game
	# No bots: the only figures near the helicopter are the two crew.
	module._bot_quota.quota_cvar.set_value("0")
	# The crew are bare links that never report a loading cover, so they would be unhurtable for the roster's 30 s.
	g.loading_fn = Callable()
	g.vehicles_on = true
	g.sync_vehicles()
	g.start(0)
	g.match_node.rules.respawn_delay_sec = 120.0
	print("vehicle_net server: ready, vehicles %s" % [g.vehicles != null])
	var ids := {}
	while ids.size() < 3:
		await get_tree().create_timer(0.5).timeout
		for id in g.player_ids():
			var p = g.player_for(id)
			if p != null and str(p.display_name) in ["Looker", "Pilot", "Gunner"]:
				ids[str(p.display_name)] = id
	var veh = g.vehicles
	var at := Vector3(0.0, 1.6, 0.0)
	veh.pads.apply([{"id": "heli", "vehicle": "heli", "pos": [at.x, at.y, at.z]}])
	var heli: Object = null
	for i in 40:
		await get_tree().create_timer(0.25).timeout
		for vehicle: Object in veh.all_vehicles():
			if vehicle.is_alive() and vehicle.def.id == &"heli":
				heli = vehicle
		if heli != null:
			break
	if heli == null:
		printerr("vehicle_net server: no helicopter")
		return
	await get_tree().create_timer(2.0).timeout
	var looker = g.player_for(ids["Looker"])
	looker.health.invulnerable = true
	for who in ["Pilot", "Gunner"]:
		g.end_spawn_protection(ids[who])
	var pilot_in: bool = veh.board(g.player_for(ids["Pilot"]), heli, &"pilot")
	var gunner_in: bool = veh.board(g.player_for(ids["Gunner"]), heli, &"gunner")
	var side: Vector3 = heli.node.global_basis.x
	side.y = 0.0
	looker.controller.teleport(heli.position() - side.normalized() * 8.0 + Vector3.UP * 0.2, 0.0, 0.0)
	print("vehicle_net server: heli at %s, pilot %s gunner %s, looker at %s" % [heli.position(), pilot_in, gunner_in, looker.position])
	var gunner = g.player_for(ids["Gunner"])
	var last := []
	while true:
		await get_tree().create_timer(0.5).timeout
		var now := [gunner.health.health, heli.health]
		if now != last:
			last = now
			print("vehicle_net server: gunner health %s alive %s seats %s hull %s at %s" % [gunner.health.health, gunner.is_alive(), heli.occupants, heli.health, gunner.position])


## A connected player with nothing to do but be seated.
func _crew() -> void:
	var link := _link(_name)
	await _until(func() -> bool: return link.is_playing(), 40.0)
	print("vehicle_net crew %s playing %s" % [_name, link.is_playing()])


func _link(who: String) -> GSClientLink:
	var link := GSClientLink.new()
	link.name = "Server"
	link.player_name = who
	link.transport_preference = "udp"
	link.udp_address = "127.0.0.1:%d" % PORT
	add_child(link)
	link.connect_to_server("127.0.0.1:%d" % PORT)
	return link


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var project := ProjectSettings.globalize_path("res://")
	var base := PackedStringArray(["--headless", "--path", project, "--audio-driver", "Dummy"])
	for child: Array in [["server", "Server"], ["crew", "Pilot"], ["crew", "Gunner"]]:
		var args := base.duplicate()
		args.append_array(["--log-file", ProjectSettings.globalize_path("%s/%s.log" % [OUT, child[1].to_lower()]),
			"res://tools/vehicle_net_play.tscn", "--", "--role", child[0], "--name", child[1], "--map", _map])
		_children.append(OS.create_process(OS.get_executable_path(), args))
		await get_tree().create_timer(25.0 if child[0] == "server" else 1.0).timeout
	var link := _link("Looker")
	_check(await _until(func() -> bool: return link.is_playing(), 40.0), "the client connects to the dedicated server")
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("mouse_capture_override", true)
	add_child(_client)
	var ready: bool = await _until(func() -> bool:
		var pl = _client.get("player")
		return pl != null and pl.is_alive(), 60.0)
	# A frame under the loading cover shows nothing of the world, and the checks above pass under it too.
	ready = ready and await _until(func() -> bool:
		var gate = _client.get("gate")
		return gate == null or gate.is_open(), 180.0)
	_check(ready, "the client is in the world, past the loading cover")
	var game = _client.get("game")
	var seen: bool = await _until(func() -> bool:
		return game.vehicles != null and _heli(game) != null and _named(game, "Gunner") != null \
			and _heli(game).node.global_position.distance_to(_named(game, "Gunner").position) < 4.0, 40.0)
	_check(seen, "the client sees the helicopter with the gunner in it")
	if not seen:
		_finish(link)
		return
	await get_tree().create_timer(2.0).timeout
	var me = _client.get("player")
	var gunner = _named(game, "Gunner")
	var heli: Object = _heli(game)
	_aim(me, gunner)
	await get_tree().create_timer(0.5).timeout
	print("  me %s gunner %s heli %s" % [me.position, gunner.position, heli.node.global_position])
	await _shot("crew_seen")
	for burst in 40:
		if not gunner.is_alive():
			break
		# Chest first, then up and down: the door gun and its mount cover part of a seated figure.
		var height: float = [0.9, 1.2, 0.7, 1.4][(burst / 6) % 4]
		_aim(me, gunner, height)
		if burst % 6 == 0:
			print("  burst %d aim +%.1f gunner %s heli %s" % [burst, height, gunner.position, heli.node.global_position])
		Input.action_press(FcBindings.FIRE)
		await get_tree().create_timer(0.15).timeout
		if burst == 0:
			await _shot("shooting")
		Input.action_release(FcBindings.FIRE)
		await get_tree().create_timer(0.35).timeout
		if burst % 12 == 11:
			_tap(FcBindings.RELOAD)
			await get_tree().create_timer(3.0).timeout
	_check(await _until(func() -> bool: return not gunner.is_alive(), 5.0), "the client's shots kill the door gunner")
	await get_tree().create_timer(1.5).timeout
	await _shot("after_gunner")
	await get_tree().create_timer(5.0).timeout
	for id in game.player_ids():
		var p = game.player_for(id)
		if p != null:
			print("  client: %s alive %s at %s visible %s" % [p.display_name, p.is_alive(), p.global_position, p.is_visible_in_tree()])
	print("  gunner body visible %s fell %s ragdolls %d" % [gunner.body_mesh.visible, gunner.get("_fell"), _client.get("ragdolls").get_child_count()])
	_check(not gunner.body_mesh.visible, "the dead gunner leaves no body mesh in the seat, only the ragdoll")
	await _shot("later")
	_finish(link)


func _heli(game: Node) -> Object:
	for vehicle: Object in game.vehicles.all_vehicles():
		if vehicle.def.id == &"heli" and vehicle.node != null and vehicle.is_alive():
			return vehicle
	return null


func _named(game: Node, who: String) -> Node3D:
	for id in game.player_ids():
		var p = game.player_for(id)
		if p != null and str(p.display_name) == who:
			return p
	return null


func _aim(me: Node3D, gunner: Node3D, height: float = 0.9) -> void:
	var d: Vector3 = (gunner.position + Vector3.UP * height) - (me.position + Vector3.UP * 1.6)
	_client.get("_sampler").look_at_angles(rad_to_deg(atan2(-d.x, -d.z)), rad_to_deg(asin(d.normalized().y)))


func _tap(action: StringName) -> void:
	for down in [true, false]:
		var e := InputEventAction.new()
		e.action = action
		e.pressed = down
		Input.parse_input_event(e)


func _check(ok: bool, what: String) -> bool:
	print("PLAY %s %s" % ["ok" if ok else "FAIL", what])
	if not ok:
		_failed += 1
	return ok


func _finish(link: GSClientLink) -> void:
	print("vehicle_net_play: %d FAIL" % _failed)
	link.queue_free()
	for pid in _children:
		OS.kill(pid)
	get_tree().quit(1 if _failed > 0 else 0)


func _shot(name: String) -> void:
	# The checks alone run headless (`hv <tree> scene`), where there is no frame to save.
	if DisplayServer.get_name() == "headless":
		return
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(ProjectSettings.globalize_path("%s/%s.png" % [OUT, name]))
	print("  wrote %s" % name)


func _until(cond: Callable, limit: float) -> bool:
	var t := 0.0
	while t < limit:
		if cond.call():
			return true
		await get_tree().create_timer(0.1).timeout
		t += 0.1
	return cond.call()

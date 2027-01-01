extends GSGameCheckSuite

## FcNetAoi: the relevance rings are off for a 16v16, on above sv_net_aoi_players with
## hysteresis, read their cvars live, and describe the same rings gs-net applies.

const FcNetAoi := preload("../game/fc_net_aoi.gd")
const FcContent := preload("../game/fc_content.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNetBridge := preload("../game/fc_net_bridge.gd")
const FcPlayer := preload("../game/fc_player.gd")

const TICK_RATE := FcContent.TICK_RATE
const ME := 101
const OTHER := 102


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _run() -> void:
	print("arena: net relevance rings")
	var console := GSConsole.new()
	add_child(console)
	var aoi := FcNetAoi.new()
	aoi.bind_cvars(console.cvar, GSConVar.FLAG_ARCHIVE)
	var interest := GSNetInterestDistance.new()
	var base := [interest.radius, interest.far_every, interest.far_distance, interest.far_tiers, interest.far_coherent, interest.aim_cone_deg]

	_check(console.get_int("sv_net_aoi_players") == 32 and is_equal_approx(console.get_float("sv_net_radius"), 120.0), "defaults: rings from the 33rd player, 120 m radius")
	_check(console.get_int("sv_net_far_every") == 2 and console.get_int("sv_net_far_tiers") == 2 and is_equal_approx(console.get_float("sv_net_far_distance"), 15.0) and is_equal_approx(console.get_float("sv_net_aim_cone"), 8.0), "defaults: far rings on (far_every 2, gs-net syncs thinned acks), two bands from 15 m, an 8 degree aim cone")

	for players in [1, 16, 31, 32]:
		var changed := GSSimFcNetRings.refresh(aoi, interest, players)
		_check(not changed and not aoi.active, "%d players: rings stay off" % players)
		_check([interest.radius, interest.far_every, interest.far_distance, interest.far_tiers, interest.far_coherent, interest.aim_cone_deg] == base, "%d players: the interest object is exactly as it was" % players)

	_check(GSSimFcNetRings.refresh(aoi, interest, 33) and aoi.active, "33 players turn the rings on")
	_check(is_equal_approx(interest.radius, 120.0) and interest.far_every == 2 and interest.far_tiers == 2 and interest.far_coherent and is_equal_approx(interest.far_distance, 15.0) and is_equal_approx(interest.aim_cone_deg, 8.0), "and set radius, divisor, bands, coherence and aim cone on the interest")
	_check(not GSSimFcNetRings.refresh(aoi, interest, 32) and aoi.active, "32 players do not turn them off again (hysteresis)")
	_check(not GSSimFcNetRings.refresh(aoi, interest, 31) and aoi.active, "nor 31")
	_check(GSSimFcNetRings.refresh(aoi, interest, 30) and not aoi.active, "30 players do")
	_check([interest.radius, interest.far_every, interest.far_distance, interest.far_tiers, interest.far_coherent, interest.aim_cone_deg] == base, "and the interest is back to what it was")

	console.set_cvar("sv_net_aoi_players", "0")
	console.set_cvar("sv_net_radius", "50")
	console.set_cvar("sv_net_far_distance", "10")
	console.set_cvar("sv_net_far_every", "4")
	console.set_cvar("sv_net_far_tiers", "3")
	console.set_cvar("sv_net_far_coherent", "0")
	console.set_cvar("sv_net_aim_cone", "15")
	_check(GSSimFcNetRings.refresh(aoi, interest, 2) and aoi.active, "sv_net_aoi_players 0 is always on")
	_check(is_equal_approx(interest.radius, 50.0) and interest.far_every == 4 and interest.far_tiers == 3 and not interest.far_coherent and is_equal_approx(interest.far_distance, 10.0) and is_equal_approx(interest.aim_cone_deg, 15.0), "cvars are read live")
	console.set_cvar("sv_net_far_every", "99")
	var _r := GSSimFcNetRings.refresh(aoi, interest, 2)
	_check(interest.far_every == 99, "sv_net_far_every has no ceiling")
	console.set_cvar("sv_net_far_tiers", "9")
	var _t := GSSimFcNetRings.refresh(aoi, interest, 2)
	_check(interest.far_tiers == 3, "sv_net_far_tiers past 4 is refused, the value stays")
	console.set_cvar("sv_net_aim_cone", "200")
	var _c := GSSimFcNetRings.refresh(aoi, interest, 2)
	_check(is_equal_approx(interest.aim_cone_deg, 15.0), "sv_net_aim_cone past 180 is refused, the value stays")
	console.set_cvar("sv_net_aim_cone", "0")
	var _z := GSSimFcNetRings.refresh(aoi, interest, 2)
	_check(interest.aim_cone_deg == 0.0, "sv_net_aim_cone 0 turns the cone off")
	console.set_cvar("sv_net_aoi_players", "9999")
	_check(GSSimFcNetRings.refresh(aoi, interest, 128) == true and not aoi.active, "9999 turns them off whatever the count")

	var a := FcNetAoi.new()
	_check(a.ring_of(0.0) == 0 and a.ring_of(15.0) == 0 and a.ring_of(15.1) == 1 and a.ring_of(30.0) == 1 and a.ring_of(30.1) == 2 and a.ring_of(120.0) == 2 and a.ring_of(120.1) == -1, "default rings: full rate to 15 m, half to 30 m, a quarter to 120 m, none past")
	_check(a.every_for(0) == 1 and a.every_for(1) == 2 and a.every_for(2) == 4, "full, half and quarter rate")
	_check(a.every_for_aimed(2, 8.0) == 2 and a.every_for_aimed(2, 8.1) == 4 and a.every_for_aimed(1, 0.0) == 2 and a.every_for_aimed(0, 0.0) == 1, "inside the aim cone the quarter band goes at half rate, nothing else changes")
	a.aim_cone_deg = 0.0
	_check(a.every_for_aimed(2, 0.0) == 4, "aim cone 0: off")
	a.far_tiers = 1
	_check(a.ring_of(80.1) == 1 and a.ring_of(120.0) == 1 and a.ring_of(15.1) == 1, "far_tiers 1: half rate to 120 m")
	a.far_tiers = 1
	a.far_every = 1
	_check(a.ring_of(119.0) == 0 and a.ring_of(120.1) == -1 and a.every_for(a.ring_of(119.0)) == 1, "far_every 1: every snapshot to 120 m, nothing past")
	console.free()
	_unsent()
	_report()


## A player past the radius leaves the client's screen and its hulls, a stalled link hides nobody, and one sent again is back.
func _unsent() -> void:
	print("arena: players the server stopped sending")
	var server := _game(true)
	var server_net := _manager(true, 1)
	# The ticks below run faster than real time, and the interest linger is two seconds of the snapshot clock.
	server_net.config.snapshot_clock_from_tick = true
	var server_bridge := _bridge(server, server_net)
	var client := _game(false)
	var client_net := _manager(false, 2)
	var client_bridge := _bridge(client, client_net)
	var link := {"up": true}
	var joins: Array[PackedByteArray] = []
	server_bridge.player_announced.connect(func(payload: PackedByteArray) -> void: joins.append(payload))
	server_net.send_fn = func(peer_id: int, payload: PackedByteArray, _d: int) -> void:
		if link["up"] and (peer_id == 0 or peer_id == 2):
			var _res: GSResult = client_bridge.call(&"receive_snapshot", payload)
	_check(server_bridge.add_player(2, ME, "Me").ok and server_bridge.add_player(3, OTHER, "Other").ok, "two players join")
	for payload in joins:
		var _joined: GSResult = client_bridge.apply_join(payload)
	var there := server.player_for(OTHER)
	var copy := client.player_for(OTHER)
	var tick := [0]
	var run := func(seconds: float) -> void:
		for i in int(seconds * TICK_RATE):
			tick[0] += 1
			server_bridge.server_tick(tick[0])
			client_net.clock.tick = tick[0] + 2
			client_bridge.client_tick(tick[0] + 2, GSFpsCommand.new(), GSWeaponCommand.new())
	client.body_rules.solid = true
	# The local player set beside the copy for the one ask, then put back.
	var hulls := func() -> int:
		var mine := client.player_for(ME).controller.state
		var was := mine.position
		mine.position = copy.controller.state.position + Vector3(1.0, 0.0, 0.0)
		var count := client.solid_hulls_for(ME).size()
		mine.position = was
		return count

	server.player_for(ME).spawn(Transform3D(Basis(), Vector3(0.0, 0.05, 0.0)), 0)
	there.spawn(Transform3D(Basis(), Vector3(0.0, 0.05, -20.0)), 0)
	run.call(4.0)
	_check(copy.visible and not copy.unsent and hulls.call() == 1, "a player standing still in range stays, and is solid", "%s %s %d" % [copy.visible, copy.unsent, hulls.call()])
	there.spawn(Transform3D(Basis(), Vector3(0.0, 0.05, -300.0)), tick[0])
	# The linger, the gap, and the interest's own cache.
	run.call(5.0)
	_check(not copy.visible and copy.unsent and hulls.call() == 0, "one past the radius is neither drawn nor solid", "%s %s %d" % [copy.visible, copy.unsent, hulls.call()])
	client_bridge.unsent.replay(true)
	run.call(1.0 / TICK_RATE)
	_check(copy.visible, "a replay may pose them")
	client_bridge.unsent.replay(false)
	run.call(1.0 / TICK_RATE)
	_check(not copy.visible, "and they are hidden again after it")
	there.spawn(Transform3D(Basis(), Vector3(0.0, 0.05, -30.0)), tick[0])
	run.call(1.0)
	var off := copy.controller.state.position.distance_to(there.controller.state.position)
	_check(copy.visible and not copy.unsent and hulls.call() == 1 and off < 0.5, "back in range they are drawn where the server has them", "%.2f m off" % off)
	link["up"] = false
	run.call(5.0)
	_check(copy.visible and not copy.unsent, "a stalled link hides nobody")


func _game(authority: bool) -> FcGame:
	var map := FcMap.new()
	map.id = &"unsent_lane"
	map.display_name = "unsent_lane"
	map.extent = 450.0
	map.wall_height = 8.0
	var _p: RefCounted = map.add_perimeter()
	var _s: RefCounted = map.add_spawn(Transform3D(Basis(), Vector3(0.0, 0.05, 0.0)))
	var game := FcGame.new()
	game.tick_rate = TICK_RATE
	game.score_limit = 0
	game.time_limit_sec = 7200.0
	game.headless = true
	game.is_authority = authority
	game.register_service = false
	add_child(game)
	_check(game.setup(map).ok, "a game sets up")
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.start(0)
	return game


func _manager(is_server: bool, peer_id: int) -> GSNetManager:
	var net := GSNetManager.new()
	net.is_server = is_server
	net.service_scope = &"server" if is_server else &"client"
	net.local_peer_id = peer_id
	net.auto_tick = false
	net.config_file = ""
	net.config = GSNetConfig.new()
	net.config.tick_rate = TICK_RATE
	net.config.snapshot_rate = FcGame.snapshot_rate_for(TICK_RATE)
	net.config.world_extent = FcGame.NET_WORLD_EXTENT
	add_child(net)
	_check(net.setup().ok, "a manager sets up")
	return net


func _bridge(game: FcGame, net: GSNetManager) -> FcNetBridge:
	var bridge := FcNetBridge.new()
	add_child(bridge)
	_check(bridge.attach(game, net).ok, "a bridge attaches")
	net.messages.seal()
	net.start()
	return bridge

extends "headless_net_base.gd"

const FcCollisionMode := preload("res://game/fc_collision_mode.gd")
const FcOwnTick := preload("res://game/fc_own_tick.gd")


## Walking into another player: the server stops the walker, the client predicted it, and a strafing blocker too.
func _solid_walk_checks(c: Dictionary) -> void:
	var server_a: FcPlayer = c.server_a
	var server_b: FcPlayer = c.server_b
	var client_game: FcGame = c.client_game
	var place: Callable = c.place
	var walk: GSFpsCommand = c.walk
	var idle: GSFpsCommand = c.idle
	var lane_x: float = c.lane_x
	var two_radii: float = c.two_radii
	place.call()
	var solid := _flight_window(2, _walk_ticks(c.server_a), 0, {2: walk, 3: idle})
	var a_z := server_a.controller.state.position.z
	var b_z := server_b.controller.state.position.z
	print("  measured: solid, closest %.3f m (two radii %.2f), A at z %.2f, B at z %.2f, worst prediction gap %.3f m" % [
		float(solid["closest"]), two_radii, a_z, b_z, float(solid["worst_aligned"])])
	_check(
		float(solid["closest"]) >= two_radii - 0.02 and float(solid["closest"]) <= two_radii + 0.25,
		"walked into another player, the server stops the walker two radii from them",
		"closest %.3f m, two radii %.2f" % [float(solid["closest"]), two_radii]
	)
	_check(
		a_z > b_z,
		"and never past them",
		"A z %.2f, B z %.2f" % [a_z, b_z]
	)
	_check(
		float(solid["worst_aligned"]) < 0.03,
		"and the walker's client predicted the stop (worst %.3f m from the server)" % float(solid["worst_aligned"])
	)
	_solid_inching_check(c)
	# A blocker that strafes across the lane and jumps, changing direction on odd ticks, between
	# the client's snapshots: both ends must meet it at the same place.
	server_a.controller.teleport(Vector3(lane_x, 0.1, 19.0), 0.0)
	server_b.controller.teleport(Vector3(lane_x, 0.1, 16.5), 0.0)
	var _settle_moving := _flight_window(0, 24, 0, {2: idle, 3: idle})
	var stops_before := FcSolidBody.hull_stops
	var moving_worst := 0.0
	var lag_repeats := 0
	var lag_worst := 0.0
	FcNetBridge.solid_trace = OS.get_environment("NC_SOLID_TRACE") == "1"
	# A leg is seven ticks at 66 Hz, and as long in seconds at any other rate: longer, and the blocker strafes clear.
	var leg_ticks := maxi(3, roundi(7.0 * float(TICK_RATE) / 66.0))
	for leg in range(14):
		var strafe := GSFpsCommand.new()
		strafe.move = Vector2(1.0 if leg % 2 == 0 else -1.0, 0.0)
		strafe.yaw = 0.0
		strafe.buttons = GSFpsCommand.BUTTON_JUMP if leg % 3 == 1 else 0
		var lean := GSFpsCommand.new()
		lean.move = Vector2(0.0, 1.0)
		lean.yaw = 0.0
		var window := _flight_window(2, leg_ticks, 0, {2: lean, 3: strafe})
		moving_worst = maxf(moving_worst, float(window["worst_aligned"]))
		lag_repeats += int(window["lag_repeats"])
		lag_worst = maxf(lag_worst, float(window["lag_worst"]))
	FcNetBridge.solid_trace = false
	var moving_stops := FcSolidBody.hull_stops - stops_before
	print("  measured: a strafing, jumping blocker, %d hull stops, worst prediction gap %.3f m" % [moving_stops, moving_worst])
	_check(
		moving_stops > 0 and moving_worst < 0.03,
		"a walk into a blocker that strafes and jumps is predicted where the server stopped it",
		"%d stops, worst %.3f m" % [moving_stops, moving_worst]
	)
	# What a shot on such a tick is rewound by: the lag is held, not aged with the command.
	_check(
		lag_repeats > 0 and lag_worst < 0.01,
		"a command repeated over a lost packet has the view lag the client's lost one carried",
		"%d repeated ticks, worst %.2f ticks apart" % [lag_repeats, lag_worst]
	)


## The view lag a walker sends, its cap, and the unlag history below tick 0.
func _solid_lag_checks(c: Dictionary) -> void:
	var server_a: FcPlayer = c.server_a
	var server_b: FcPlayer = c.server_b
	var client_game: FcGame = c.client_game
	var place: Callable = c.place
	var walk: GSFpsCommand = c.walk
	var idle: GSFpsCommand = c.idle
	var session_a: int = c.session_a
	# The newest command in each packet is the encoded one, and the server keeps the first copy.
	var walker_lag := _server_bridge.behaviour_for(session_a).last_view_lag
	_check(
		walker_lag >= 0.0,
		"a walker that never fires still sends its view lag while solid (%.2f ticks)" % walker_lag
	)
	var saved_unlag := _server_game.max_unlag_ms
	var cap := _server_game.collision_lag(127.0)
	_check(
		cap > 0.0 and cap <= FcGame.COLLISION_LAG_MAX_SEC * float(_server_game.tick_rate) + 0.001 and _server_game.collision_lag(2.5) == 2.5,
		"a claimed view lag of 127 ticks collides at most %.0f back" % cap
	)
	# No event link here: RULES handed over as the link would carry it.
	var relay := func(rules: Dictionary) -> void:
		var bytes := _server_bridge.encode_event(FcEvents.Kind.RULES, FcEvents.write_rules(rules))
		for peer_id in _clients:
			var _r: GSResult = _clients[peer_id]["bridge"].receive_event(bytes)
	_server_game.movement_rules_changed.connect(relay)
	_server_game.max_unlag_ms = 0.0
	_check(
		_server_game.collision_lag(4.0) < 0.0 and client_game.collision_lag(4.0) < 0.0,
		"with fc_max_unlag_ms 0 both ends collide with the present (the limit travels in RULES)",
		"client limit %.0f" % client_game.max_unlag_ms
	)
	_server_game.max_unlag_ms = saved_unlag
	_server_game.movement_rules_changed.disconnect(relay)
	_check(
		_server_game.unlag_position_at(_server_game.player_ids()[0], -0.5) == null,
		"a view tick below 0 finds no history, not the unfilled last slot at the origin"
	)
	_solid_lag_height_check(c)


## A lag-compensated hull is as tall as the player was on the tick the mover saw, not as they are now.
func _solid_lag_height_check(c: Dictionary) -> void:
	var server_a: FcPlayer = c.server_a
	var server_b: FcPlayer = c.server_b
	var place: Callable = c.place
	var idle: GSFpsCommand = c.idle
	var crouch := GSFpsCommand.new()
	crouch.buttons = GSFpsCommand.BUTTON_CROUCH
	place.call()
	server_b.controller.teleport(Vector3(c.lane_x, 0.1, 17.5), 0.0)
	var _down := _flight_window(0, 40, 0, {2: idle, 3: crouch})
	var crouched := FcSolidBody.height_of(server_b.controller)
	var client_game: FcGame = c.client_game
	var shown: Array = client_game.solid_hulls_for(int(c.session_a), client_game.current_tick())
	var drawn := (shown[0] as AABB).size.y if shown.size() == 1 else -1.0
	_check(absf(drawn - crouched) < 0.01, "the predicting client's hull of a crouched player is crouched too",
		"hull %.3f m of %d, server %.3f" % [drawn, shown.size(), crouched])
	var _up := _flight_window(0, 4, 0, {2: idle, 3: idle})
	var mover: Object = _server_bridge.behaviour_for(int(c.session_a))
	# A view read at the lag alone: no snapshot pair left over from the walk before.
	var saved_view := {}
	for field: StringName in [&"last_view_lag", &"last_view_back", &"last_view_tick", &"last_view_span"]:
		saved_view[field] = mover.get(field)
	mover.set(&"last_view_lag", 12.0)
	mover.set(&"last_view_back", -1)
	mover.set(&"last_view_tick", -1)
	mover.set(&"last_view_span", 0)
	_server_game._ensure_roster()
	if ClassDB.class_has_method(&"GSSimHullRows", &"lagged"):
		# The native path is the players' loop's: file the grid as the loop does.
		var cells: Object = ClassDB.instantiate(&"GSSimHullWorld")
		var slots := PackedFloat64Array()
		for p: FcPlayer in _server_game._roster:
			var feet: Vector3 = p.controller.state.position
			# x, y, z, radius, stand height, flags (1 present, 2 alive).
			slots.append_array([feet.x, feet.y, feet.z, p.controller.tunables.radius,
				p.controller.tunables.stand_height, 3.0 if p.is_alive() else 1.0])
		cells.begin(_server_game._roster_ids, slots, _server_game.body_rules.pair_fn, _server_game.HULL_REACH_SQ)
		_server_game._hull_grid._native = cells
		_server_game._hull_grid.live = true
		var got: Array = _server_game.solid_hulls_for(server_a.player_id, _server_game.current_tick())
		_server_game._hull_grid.live = false
		var tall := (got[0] as AABB).size.y if got.size() == 1 else -1.0
		_check(
			absf(tall - crouched) < 0.01 and FcSolidBody.height_of(server_b.controller) > crouched + 0.05,
			"a lag-compensated hull has the height the mover saw",
			"hull %.3f m of %d, seen %.3f, now %.3f" % [tall, got.size(), crouched, FcSolidBody.height_of(server_b.controller)])
	else:
		_check(true, "a lag-compensated hull has the height the mover saw (skipped: GameSpice Sim has no lagged hulls)")
	for field: StringName in saved_view:
		mover.set(field, saved_view[field])
	var _rise := _flight_window(0, 24, 0, {2: idle, 3: idle})


## With mp_solidplayers 0 the same walk passes through, predicted so; solidity is restored after.
func _solid_off_checks(c: Dictionary) -> void:
	var server_a: FcPlayer = c.server_a
	var server_b: FcPlayer = c.server_b
	var client_game: FcGame = c.client_game
	var place: Callable = c.place
	var walk: GSFpsCommand = c.walk
	var idle: GSFpsCommand = c.idle
	_server_game.body_rules.solid = false
	client_game.body_rules.solid = false
	for peer_id in _clients:
		(_clients[peer_id]["bridge"] as FcNetBridge).game.body_rules.solid = false
	place.call()
	var through := _flight_window(2, _walk_ticks(c.server_a), 0, {2: walk, 3: idle})
	print("  measured: mp_solidplayers 0, closest %.3f m, A at z %.2f, worst prediction gap %.3f m" % [
		float(through["closest"]), server_a.controller.state.position.z, float(through["worst_aligned"])])
	_check(
		server_a.controller.state.position.z < server_b.controller.state.position.z - 1.0,
		"at mp_solidplayers 0 the same walk passes through them",
		"A z %.2f, B z %.2f" % [server_a.controller.state.position.z, server_b.controller.state.position.z]
	)
	_check(
		float(through["worst_aligned"]) < 0.03,
		"and is predicted so (worst %.3f m)" % float(through["worst_aligned"])
	)

	_server_game.body_rules.solid = true
	for peer_id in _clients:
		(_clients[peer_id]["bridge"] as FcNetBridge).game.body_rules.solid = true


## Teammates pass by default, enemies stop, mp_teamblock and the !noblock state string flip the pair on both ends.
func _solid_team_checks(c: Dictionary) -> void:
	var server_a: FcPlayer = c.server_a
	var server_b: FcPlayer = c.server_b
	var client_game: FcGame = c.client_game
	var place: Callable = c.place
	var walk: GSFpsCommand = c.walk
	var idle: GSFpsCommand = c.idle
	# Teams: teammates pass through each other by default (mp_teamblock 0), predicted so on the
	# walker's client; enemies still stop; a player's !block / !noblock request travels as the
	# mp_blockstate string and flips the pair on both ends.
	var games: Array[FcGame] = [_server_game]
	for peer_id in _clients:
		games.append((_clients[peer_id]["bridge"] as FcNetBridge).game)
	var ids := [server_a.player_id, server_b.player_id]
	var sides := {ids[0]: "1", ids[1]: "1"}
	for g in games:
		if g.noblock == null:
			var _made := g.make_noblock(false)
		g.block_rules.side_fn = func(id: Variant) -> Variant: return sides.get(int(id), "")
	place.call()
	var mates := _flight_window(2, _walk_ticks(c.server_a), 0, {2: walk, 3: idle})
	_check(
		server_a.controller.state.position.z < server_b.controller.state.position.z - 1.0,
		"teammates pass through each other by default (mp_teamblock 0)",
		"A z %.2f, B z %.2f" % [server_a.controller.state.position.z, server_b.controller.state.position.z]
	)
	_check(float(mates["worst_aligned"]) < 0.03,
		"and the walker's client predicted the pass (worst %.3f m)" % float(mates["worst_aligned"]))

	sides[ids[1]] = "2"
	place.call()
	var foes := _flight_window(2, _walk_ticks(c.server_a), 0, {2: walk, 3: idle})
	_check(server_a.controller.state.position.z > server_b.controller.state.position.z
		and float(foes["worst_aligned"]) < 0.03, "enemies still stop, predicted",
		"A z %.2f, B z %.2f" % [server_a.controller.state.position.z, server_b.controller.state.position.z])

	_check_collision_modes(games)

	sides[ids[1]] = "1"
	for g in games:
		g.block_rules.config.team_block = true
	place.call()
	var forced := _flight_window(2, _walk_ticks(c.server_a), 0, {2: walk, 3: idle})
	_check(server_a.controller.state.position.z > server_b.controller.state.position.z
		and float(forced["worst_aligned"]) < 0.03, "mp_teamblock 1 makes teammates stop, predicted")

	_check(_server_game.block_rules.request(ids[0], [GSTeamBlockRules.Relation.TEAM], 0).ok,
		"a !noblock request is accepted")
	for g in games:
		if g != _server_game:
			g.block_rules.apply_state_string(_server_game.block_rules.state_string())
	place.call()
	var asked := _flight_window(2, _walk_ticks(c.server_a), 0, {2: walk, 3: idle})
	_check(server_a.controller.state.position.z < server_b.controller.state.position.z - 1.0
		and float(asked["worst_aligned"]) < 0.03,
		"and with the state string on the client too, the pair passes, predicted",
		"A z %.2f, B z %.2f, worst %.3f m" % [server_a.controller.state.position.z,
			server_b.controller.state.position.z, float(asked["worst_aligned"])])

	for g in games:
		g.block_rules.config.team_block = false
		g.block_rules.clear()
		g.block_rules.side_fn = Callable()


## A client follows the server onto an imported combat surf map, and predicts on it. Only an imported map exercises that the client builds its solid itself,
## moves on a surf profile it derives locally, and spawns 190 m out, past the old 128 m extent.
func _follow_onto_imported(
	host: GSMapSyncHost, client_game: FcGame, client_entry: Dictionary, peer: int,
	back_to: StringName
) -> void:
	var changed: GSResult = await host.change_to(IMPORTED_MAP)
	_check(changed.ok and _server_game.map.id == IMPORTED_MAP and client_game.map.id == IMPORTED_MAP,
		"the server changes to an imported combat surf map and the client follows",
		str(changed.error) if not changed.ok else String(client_game.map.id))

	var solid := client_game.map.collision_root
	_check(solid != null and solid.is_inside_tree() and solid.get_child_count() > 0
		and solid != _server_game.map.collision_root,
		"the client built the map's solid itself",
		"%d shapes" % (solid.get_child_count() if solid != null else -1))

	var session_id := int(client_entry["session"])
	var client_bridge: FcNetBridge = client_entry["bridge"]
	var on_server: FcPlayer = _server_bridge.behaviour_for(session_id).player
	var on_client: FcPlayer = client_bridge.behaviour_for(session_id).player
	_check(is_equal_approx(on_client.controller.tunables.gravity, float(FcPlayer.SURF_TUNABLES["gravity"]))
		and is_equal_approx(on_client.controller.tunables.air_accelerate, 150.0),
		"and moves its player on the genre's air control there, as the server does",
		"gravity %.2f, air %.0f" % [on_client.controller.tunables.gravity, on_client.controller.tunables.air_accelerate])

	var at := on_server.controller.state.position
	var nearest := INF

	for spawn in _server_game.map.spawns:
		nearest = minf(nearest, spawn.origin.distance_to(at))

	_check(nearest < 0.5, "the server put the player at one of the map's spawns, %.0f m out" % Vector2(at.x, at.z).length(),
		"%.1f m from the nearest" % nearest)

	var _settle := _flight_window(peer, 48, 0)
	var gap := on_client.controller.state.position.distance_to(on_server.controller.state.position)
	_check(gap < 0.1, "and the client's predicted player followed it, past the old 128 m extent",
		"%.2f m apart (client %s, server %s)" % [gap, on_client.controller.state.position, at])

	_wait_until_live()
	# The drop onto the surf lasts seconds, not a number of ticks: a jump pressed in the air
	# expires from the jump buffer, and a held button is not pressed again on landing.
	_wait_until_grounded(peer, on_server, on_client)
	var start_y := on_server.controller.state.position.y
	var peak := [start_y]
	var watch := func(_t: int, state: GSFpsState) -> void: peak[0] = maxf(peak[0], state.position.y)
	on_server.controller.simulated.connect(watch)
	var hop := _flight_window(peer, 64, GSFpsCommand.BUTTON_JUMP)
	on_server.controller.simulated.disconnect(watch)
	print("  measured: imported map, jump peak %.2f m, worst gap %.2f m (%s)" % [
		float(peak[0]) - start_y, float(hop["worst_gap"]), hop["worst_at"]
	])
	_check(float(peak[0]) - start_y > 0.8 and float(hop["worst_gap"]) < 0.05,
		"jumping on it, the client predicts the server to within five centimetres",
		"peak %.2f m, worst %.2f m" % [float(peak[0]) - start_y, float(hop["worst_gap"])])

	# A booster: the map's mechanics run inside prediction on the client exactly as on the
	# server, from the map each end loaded, so a player thrown at 47 m/s is predicted
	# thrown. A client that left them to the server would be corrected across the map.
	var booster := {}
	for p: Dictionary in _server_game.map.mechanics.pushes:
		var push: Vector3 = p["push"]
		if not p["once"] and (p["box"] as AABB).size.y < 0.5 and Vector2(push.x, push.z).length() \
				> Vector2(booster.get("push", Vector3.ZERO).x, booster.get("push", Vector3.ZERO).z).length():
			booster = p
	var pad: AABB = booster["box"]
	var on_pad := Vector3(pad.get_center().x, pad.end.y + 0.02, pad.get_center().z)
	on_server.controller.teleport(on_pad, 0.0, 0.0)
	var boosted := _flight_window(peer, 48, 0)
	var carried := on_server.controller.state.position.distance_to(on_pad)
	print("  measured: imported map, booster carried the player %.1f m, worst gap %.2f m, %.3f m against the server's same tick" % [
		carried, float(boosted["worst_gap"]), float(boosted["worst_aligned"])
	])
	_check(carried > 20.0, "a booster on it carries the server's player on at its speed",
		"%.1f m in 48 ticks" % carried)
	# Both ends on the same tick (a real link's order); measured 0.02 m at 47 m/s.
	# The harness's tick of lead is 0.74 m by itself, so a 0.1 tolerance on the unaligned gap would not do.
	_check(float(boosted["worst_aligned"]) < 0.05,
		"and the client predicts the push with it, tick for tick",
		"worst %.3f m against the server's same tick, %.2f m at the same moment" % [
			float(boosted["worst_aligned"]), float(boosted["worst_gap"])])

	var back: GSResult = await host.change_to(back_to)
	_check(back.ok and client_game.map.id == back_to and client_game.map.collision_root == null,
		"and back to %s, with the imported solid gone from the client too" % back_to,
		str(back.error) if not back.ok else "")


## Runs idle windows until both ends have [param on_server]'s player standing, for at most ten seconds of ticks.
func _wait_until_grounded(peer: int, on_server: FcPlayer, on_client: FcPlayer) -> void:
	var left := int(_server_game.tick_rate) * 10
	while left > 0 and not (on_server.controller.state.mode == GSFpsState.Mode.GROUND
			and on_client.controller.state.mode == GSFpsState.Mode.GROUND):
		var _idle := _flight_window(peer, 4, 0)
		left -= 4


## A blocker that inches toward the walker steps over the wire's 8 mm position grid into them: the overlap must not let the walker through.
func _solid_inching_check(c: Dictionary) -> void:
	var server_a: FcPlayer = c.server_a
	var server_b: FcPlayer = c.server_b
	var walk: GSFpsCommand = c.walk
	var idle: GSFpsCommand = c.idle
	var lane_x: float = c.lane_x
	var two_radii: float = c.two_radii
	server_a.controller.teleport(Vector3(lane_x, 0.1, 19.0), 0.0)
	server_b.controller.teleport(Vector3(lane_x, 0.1, 17.5), 0.0)
	var _settle_inching := _flight_window(0, 24, 0, {2: idle, 3: idle})
	var inch := GSFpsCommand.new()
	inch.move = Vector2(0.0, -0.05)
	inch.yaw = 0.0
	var inching := _flight_window(2, 198, 0, {2: walk, 3: inch})
	var past := server_b.controller.state.position.z - server_a.controller.state.position.z
	print("  measured: a blocker inching toward the walker, closest %.4f m, walker %.3f m short of them, worst prediction gap %.3f m" % [
		float(inching["closest"]), -past, float(inching["worst_aligned"])])
	_check(
		past < 0.0 and float(inching["closest"]) >= two_radii - 0.05 and float(inching["worst_aligned"]) < 0.03,
		"a walker held against a player inching toward them does not walk through",
		"closest %.4f m, two radii %.2f, %.3f m past" % [float(inching["closest"]), two_radii, past]
	)


## Ticks a walk from the start of the lane needs to end past a blocker six metres on, at the walker's run speed.
func _walk_ticks(walker: FcPlayer) -> int:
	return maxi(96, ceili(8.5 / walker.controller.tunables.max_speed * float(TICK_RATE)))


## Each `mp_playercollision` value sets the pair of block rules that reads back as it.
func _check_collision_modes(games: Array[FcGame]) -> void:
	var rules: Object = games[0].block_rules
	_check(FcCollisionMode.mode_of(rules) == "enemy", "player collision is enemies only by default")
	for mode: String in FcCollisionMode.MODES:
		_check(FcCollisionMode.set_on(rules, mode) and FcCollisionMode.mode_of(rules) == mode,
			"mp_playercollision %s reads back from the block rules" % mode)
	var _back := FcCollisionMode.set_on(rules, "enemy")

	var above: Array = [AABB(Vector3(-0.4, 1.2, -0.4), Vector3(0.8, 1.8, 0.8))]
	_check(FcOwnTick.native.covered(above, Vector3.ZERO, 1.2, 1.8, 0.4), "a player resting on a crouched one holds it down")
	_check(not FcOwnTick.native.covered(above, Vector3(2.0, 0.0, 0.0), 1.2, 1.8, 0.4), "a player off to the side does not")
	_check_collision_cvars_return()


class ReloadHost:
	func add_command(_name: String, _run: Callable, _about: String = "", _usage: String = "") -> Variant:
		return null


## A module that unloads takes its cvars along; the next one brings them back, with what was chosen.
func _check_collision_cvars_return() -> void:
	var game := FcGame.new()
	var console := GSConsole.new()
	var add := func(n: String, value: String, about: String = "", flags: int = 0) -> GSConVar:
		return console.cvar(n, value, about, flags)
	var host := ReloadHost.new()
	var first := FcCollisionMode.serve(game, add, console, host)
	console.find_cvar(FcCollisionMode.CVAR).force_set("all")
	console.find_cvar("mp_blockstate").force_set("7=00")
	for cv_name in ["mp_teamblock", "mp_enemyblock", "mp_blockcmd", "mp_blockcmd_relations", "mp_blockscope",
			"mp_blockstate", FcCollisionMode.CVAR]:
		console.unregister_cvar(cv_name)
	var second := FcCollisionMode.serve(game, add, console, host)
	var mode: GSConVar = console.find_cvar(FcCollisionMode.CVAR)
	_check(first.ok and second.ok and mode != null and console.find_cvar("mp_teamblock") != null,
		"a reloaded module gets the collision cvars back", "%s / %s" % [first.error, second.error])
	var requests := String(game.block_rules.call(&"state_string"))
	_check(mode.get_string() == "all" and requests == "7=00",
		"and the chosen mode and the players' !noblock requests", "%s, %s" % [mode.get_string(), requests])
	mode.force_set("none")
	var none: bool = not game.block_rules.blocks(1, 2) and not game.body_rules.blocks(1, 2)
	mode.force_set("all")
	_check(none and game.block_rules.blocks(1, 2) and game.body_rules.blocks(1, 2),
		"the new cvar moves the rules the game collides by")
	game.free()

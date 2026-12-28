extends Node

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")

## Converted-map buttons and doors through the whole game: the use key presses the button a player looks at,
## the door moves on the host and on a mirror fed the host's state, and a map with no movers pays nothing.
##
## [codeblock]
## godot --headless --path . res://examples/headless_mapuse.tscn
## [/codeblock]

const FcTickRescale := preload("res://game/fc_tick_rescale.gd")
const TICK_RATE := 64
const EXPECTED_CHECKS := 19
const MAP := &"surf_forbidden_ways_2nd"

var _checks := 0
var _failed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _fps(pitch: float) -> GSFpsCommand:
	var c := GSFpsCommand.new()
	c.pitch = pitch
	return c


func _use(down: bool) -> GSWeaponCommand:
	var c := GSWeaponCommand.new()
	c.pitch = -89.0
	c.set_button(GSWeaponCommand.BUTTON_USE, down)
	return c


## Ticks the game with the player held at [param at], looking straight down, the use key as given.
func _step(game: FcGame, id: int, at: Vector3, down: bool, ticks: int) -> void:
	for _k in ticks:
		var p := game.player_for(id)
		p.controller.state.position = at
		p.controller.state.pitch = -89.0
		game.tick({id: [_fps(-89.0), _use(down)]})
		p.controller.state.position = at
		if p.view != null:
			p.view.global_position = at + Vector3(0.0, 1.6, 0.0)
		await get_tree().physics_frame


func _door_y(world: GSMapWorld) -> float:
	var e: GSMapEntity = world.io.entity_of(293)
	return e.node.global_position.y if e.node != null else NAN


func _run() -> void:
	var game := FcGame.new()
	game.name = "G"
	game.tick_rate = TICK_RATE
	game.headless = true
	game.register_service = false
	game.mode = FcMode.team_deathmatch()
	add_child(game)
	var map: FcMap = FcMap.imported(MAP)
	if map == null:
		print("  skip  %s is not linked (fc-surf-dm-maps)" % MAP)
		get_tree().quit(0)
		return
	var ready := game.setup(map)
	_check(ready.ok, "a game sets up", str(ready.error))
	game.start(0)
	var _a := game.add_player(21, "A")
	game.tick({})
	var mio = game.map_io
	_check(mio != null, "a map with movers builds a mover world")
	if mio == null:
		get_tree().quit(1)
		return
	var world: GSMapWorld = mio.world
	var button_at: Vector3 = world.io.entity_of(39).origin(world.io)
	var stand := button_at + Vector3(0.0, 1.0, 0.0) - Vector3(0.0, 1.6, 0.0)

	# A mirror: a second game that is a client, fed what the host sends.
	var mirror_game := FcGame.new()
	mirror_game.name = "M"
	mirror_game.tick_rate = TICK_RATE
	mirror_game.headless = true
	mirror_game.register_service = false
	mirror_game.is_authority = false
	mirror_game.mode = FcMode.team_deathmatch()
	add_child(mirror_game)
	var _r := mirror_game.setup(FcMap.imported(MAP))
	var mirror = mirror_game.map_io
	_check(mirror != null and not mirror.is_authority, "a client game builds the mirror, without authority")
	var sent := [0, {}]
	mio.transport.raw_send = func(_peer, payload) -> void:
		sent[0] += 1
		sent[1] = payload.duplicate(true)
		mirror.receive(payload)
	mio.add_peer(7)
	game.tick({})
	await get_tree().physics_frame
	_check(sent[0] > 0, "a new peer is sent the mover snapshot", str(sent[0]))

	await _step(game, 21, stand, false, 2)
	var player := game.player_for(21)
	var info: Dictionary = mio.aim_of(player)
	_check(not info.is_empty() and bool(info["in_range"]) and info["label"] != "", "looking down at the button shows the prompt", str(info.get("label", "-")))
	var start_y := _door_y(world)
	await _step(game, 21, stand, true, 10)
	await _step(game, 21, stand, false, 2)
	await _step(game, 21, stand, false, TICK_RATE)
	var opened := _door_y(world)
	_check(opened - start_y > 1.0, "E on the button opens the jail door on the host, once", "%.2f -> %.2f" % [start_y, opened])
	await get_tree().physics_frame
	var mirrored := _door_y(mirror.world)
	_check(absf(mirrored - opened) < 0.3, "and the client's mirror door is there too", "host %.2f, mirror %.2f" % [opened, mirrored])
	_test_state_kept(mirror_game, sent[1])

	var sky_info: Dictionary = mio.aim_from(stand + Vector3(0.0, 1.6, 0.0), Vector3(0.0, 1.0, 0.0))
	_check(sky_info.is_empty(), "looking away shows no prompt, so a pickup's prompt may show")
	_check(not mio.press_for(_AimAway.new(stand + Vector3(0.0, 1.6, 0.0)), 21), "and the key is not spent on nothing, so a dropped weapon can take it")

	_test_bodies_and_plain(mio, world, player, game)
	_test_end_setup(mio, world)
	_test_retier(game, mio)

	var ok := _failed == 0 and _checks == EXPECTED_CHECKS
	print("%d checks, %d failed (expected %d)" % [_checks, _failed, EXPECTED_CHECKS])
	get_tree().quit(0 if ok else 1)


## Movers see the host's living players as bodies; a map without movers builds none.
func _test_bodies_and_plain(mio: Object, world: GSMapWorld, player: Object, game: FcGame) -> void:
	var live: Array = mio.bodies()
	_check(live.size() == 1 and int(live[0]["id"]) == 21 and (live[0]["position"] as Vector3).is_equal_approx(player.controller.state.position), "the host hands its living players to the movers as bodies")
	var before: Vector3 = player.controller.state.position
	world.io.carry_body(21, Vector3(0.0, 2.0, 0.0), null)
	_check(absf(player.controller.state.position.y - before.y - 2.0 / TICK_RATE) < 0.0001, "a mover's carry displaces the player by velocity over the tick")
	var hp: float = player.health.health
	# Warmup refuses every hit (99180233); the crush is judged in a live match.
	game.match_node.state = GSMatch.State.LIVE
	world.io.damage_fn.call(21, 10.0, "crush", null)
	_check(player.health.health < hp, "and a crush is world damage through gs-combat", "%s -> %s" % [hp, player.health.health])

	var plain := FcGame.new()
	plain.name = "P"
	plain.tick_rate = TICK_RATE
	plain.headless = true
	plain.register_service = false
	plain.mode = FcMode.team_deathmatch()
	add_child(plain)
	var _s := plain.setup(FcMap.dm_atrium())
	_check(plain.map_io == null, "a map with no movers builds no mover world and costs nothing")


## A round timer's setup gates open as the world is built (the arena has no setup phase of its own).
func _test_end_setup(mio: Object, world: GSMapWorld) -> void:
	var probe := world.io.spawn_record({"classname": "math_counter", "targetname": "setup_probe", "pairs": [], "outputs": []}) as GSMapCounter
	var _t := world.io.spawn_record({"classname": "team_round_timer", "pairs": [["setup_length", "60"]], "outputs": [
		{"output": "OnSetupFinished", "target": "setup_probe", "input": "Add", "param": "1", "delay": 0.0, "times": -1}]})
	mio.rounds.open()
	_check(probe.value == 1.0, "a round timer's setup-finished outputs are fired, so setup gates open", str(probe.value))


## State that arrives before a client has built its movers, for another map, or while its clock runs ahead of the host's.
func _test_state_kept(client: FcGame, told: Dictionary) -> void:
	var mirror: Object = client.map_io
	var io: GSMapIO = mirror.world.io
	var early := told.duplicate(true)
	early["map"] = String(client.map.id)
	var other := early.duplicate(true)
	other["map"] = "another-map"
	client.map_io = null
	client.map_held.take(client, early)
	client.map_held.take(client, other)
	client.map_io = mirror
	io.now = 1
	client.map_held.release(client)
	_check(io.now == int(told["tick"]), "state sent before the client built its movers reaches them afterwards", str(io.now))
	io.now = int(told["tick"]) + 900
	client.map_held.take(client, early)
	_check(io.now == int(told["tick"]), "and a client whose clock ran ahead still takes the host's", str(io.now))
	var slower := early.duplicate(true)
	slower["rate"] = TICK_RATE / 2
	io.now = 1
	client.map_held.take(client, slower)
	var waited := io.now == 1
	client.tick_rate = TICK_RATE / 2
	client.map_held.release(client)
	client.tick_rate = TICK_RATE
	_check(waited and io.now == int(told["tick"]), "state counted at a new tick rate waits until the client runs at it", str(io.now))


## A setup phase lasts as many seconds after the server drops its tick rate.
func _test_retier(game: FcGame, mio: Object) -> void:
	mio.rounds.until = mio.world.io.now + 20 * TICK_RATE
	game.setup_until = game.current_tick() + 20 * TICK_RATE
	var lower := TICK_RATE / 2
	game.set_tick_rate(lower)
	FcTickRescale.apply(game, TICK_RATE, lower)
	_check(absf(mio.rounds.setup_left() - 20.0) < 0.2, "a setup phase keeps its seconds when the tick rate changes", str(mio.rounds.setup_left()))
	_check(absi(game.setup_until - game.current_tick() - 20 * lower) <= 1, "and so does the objectives' lock", str(game.setup_until - game.current_tick()))


## Stands in for a player who looks along +Y.
class _AimAway:
	var at: Vector3

	func _init(pos: Vector3) -> void:
		at = pos

	func muzzle_position() -> Vector3:
		return at

	func aim_direction() -> Vector3:
		return Vector3.UP

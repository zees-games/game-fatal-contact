extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcDrops := preload("../game/fc_drops.gd")
const FcSideLoops := preload("../game/fc_side_loops.gd")

## The dropped weapons' clock (`sv_weapon_drop_native_tick`, GSSimDropClock) ages, stills, rests and expires them as the
## script walk does; and the pickup field's respawn waits and takers (`sv_pickup_native`, `sv_native_drop_takers`) give a
## match the script's takes and returns, tick for tick. Fails when the library lacks either.

const TICK_RATE := 66
const PLAYERS := 8
const DROPS := 24
const CLOCK_TICKS := 260
const MATCH_TICKS := 660

const SECTIONS := 2
const CHECKS := 12

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: dropped weapons and pickups, gs-sim against the script")
	await _clock_section()
	await _pickup_section()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _first_diff(a: PackedStringArray, b: PackedStringArray) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())


func _clock_section() -> void:
	_entered += 1
	_check(ClassDB.class_exists(&"GSSimDropClock"), "the library has GSSimDropClock")
	var script := await _age(false)
	var native := await _age(true)
	_check(not script["rows"] and native["rows"], "rows aged them only with native_tick on")
	_check(script["rests"] > 0 and script["removed"] > 0, "drops came to rest (%d) and expired (%d)" % [script["rests"], script["removed"]])
	var lane: PackedStringArray = script["trace"]
	var other: PackedStringArray = native["trace"]
	var first := _first_diff(lane, other)
	_check(lane.size() == CLOCK_TICKS and first < 0, "every tick's ages, delays, rests, poses and removals are the script's",
		"first differing tick %d" % first)
	_completed += 1


## Ticks by hand with no physics step between, so both runs see the velocities and poses set here.
func _age(use_native: bool) -> Dictionary:
	var drops := GSWeaponDrops.new()
	drops.is_authority = true
	drops.rules = GSWeaponDropRules.new()
	drops.rules.native_tick = use_native
	drops.rules.lifetime = 2.5
	drops.rules.settle_max_sec = 0.9
	drops.rules.sleep_time = 0.25
	drops.rules.scan_interval = 0.1
	drops.rules.max_count = 64
	drops.set_physics_process(false)
	add_child(drops)
	drops.set_physics_process(false)
	drops.seed_rng(41)
	var gone := PackedStringArray()
	drops.removed.connect(func(id: int, taker: int) -> void:
		gone.append("%d:%d" % [id, taker]))
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var trace := PackedStringArray()
	var rests := 0
	for t in CLOCK_TICKS:
		if t % 5 == 0 and t / 5 < DROPS:
			var _id := drops.spawn({"id": &"rifle", "magazine": 7, "reserve": 0},
				Vector3(t / 5, 2.0, 0.0), Vector3(0.0, rng.randf_range(-1.0, 1.0), rng.randf_range(-2.0, 2.0)), 0)
		for id: int in drops._entries.keys():
			var body: RigidBody3D = drops._entries[id]["body"]
			var roll := rng.randf()
			# Most lie still; some move on, some start again, and a few fall out of the world.
			if id % 3 == 0 or roll < 0.03:
				body.linear_velocity = Vector3(1.5, 0.0, 0.0)
			else:
				body.linear_velocity = Vector3.ZERO
			body.angular_velocity = Vector3.ZERO
			if roll > 0.996:
				body.global_position.y = -400.0
		drops.tick(1.0 / TICK_RATE)
		if drops._rows != null:
			drops._sync_times()
		var row := ""
		for id: int in drops._entries.keys():
			var e: Dictionary = drops._entries[id]
			var body: RigidBody3D = e["body"]
			row += var_to_str([id, e["age"], e["delay"], e["still"], e["rest"], e.get("moving", 0.0), body.global_position])
			rests += int(e["rest"])
		trace.append(row + "|" + ",".join(gone))
	var out := {"trace": trace, "rests": rests, "removed": gone.size(), "rows": drops._rows != null}
	drops.clear()
	remove_child(drops)
	drops.queue_free()
	await get_tree().process_frame
	return out


func _pickup_section() -> void:
	_entered += 1
	_check(ClassDB.class_exists(&"GSSimDeadlines") and ClassDB.class_exists(&"GSSimPickupReach"), "the library has GSSimDeadlines and GSSimPickupReach")
	var was := [FcDrops.pickup_native, FcSideLoops.roster_takers]
	FcDrops.pickup_native = false
	FcSideLoops.roster_takers = false
	var script := await _play()
	FcDrops.pickup_native = true
	FcSideLoops.roster_takers = true
	var native := await _play()
	FcDrops.pickup_native = was[0]
	FcSideLoops.roster_takers = was[1]
	_check(not script["waits"] and native["waits"], "gs-sim held the respawn waits only with sv_pickup_native on")
	_check(not script["named"] and native["named"], "gs-sim named the takers only with the switches on")
	_check(script["taken"] > 8, "pickups were taken (%d)" % script["taken"])
	_check(script["returned"] > 0, "packs came back (%d)" % script["returned"])
	var lane: PackedStringArray = script["trace"]
	var other: PackedStringArray = native["trace"]
	var first := _first_diff(lane, other)
	_check(lane.size() == MATCH_TICKS and first < 0, "every tick's drops and health are the script's", "first differing tick %d" % first)
	_check(script["events"] == native["events"], "takes and drops are the script's, in order", "first differing event %d" % _first_diff(script["events"], native["events"]))
	_check(script["taken"] == native["taken"], "as many takes", "%d and %d" % [script["taken"], native["taken"]])
	_completed += 1


func _play() -> Dictionary:
	var game := FcGame.new()
	game.name = "Arena_pickups_%d" % int(FcDrops.pickup_native)
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	var players: Array[FcPlayer] = []
	for i in PLAYERS:
		var made := game.add_player(100 + i, "P%d" % i)
		if made.ok:
			players.append(made.value)
	game.start(0)
	game.tick({})
	await get_tree().physics_frame
	var spots: Array = []
	for i in 4:
		spots.append({"kind": FcDrops.Kind.HEALTH, "at": players[i].controller.state.position + Vector3(2.5, 0.0, 0.0)})
	game.drops.packs_enabled = true
	game.drops.pack_respawn_sec = 1.0
	game.drops.set_packs(spots, game.current_tick())
	var events := PackedStringArray()
	var taken := [0]
	var returned := [0]
	game.drops.taken.connect(func(id: int, taker: int) -> void:
		taken[0] += 1
		events.append("%d taken %d by %d" % [game.current_tick(), id, taker]))
	game.drops.dropped.connect(func(id: int, kind: int, at: Vector3, _from: Vector3, value: int) -> void:
		returned[0] += int(id >= FcDrops.PACK_ID_BASE)
		events.append("%d dropped %d %d %d %s" % [game.current_tick(), id, kind, value, var_to_str(at)]))
	var homes: Array[Vector3] = []
	for p in players:
		homes.append(p.controller.state.position)
	var trace := PackedStringArray()
	for t in MATCH_TICKS:
		if t % 33 == 0:
			# Half the players step onto a pack, hurt; the rest step home.
			for i in players.size():
				var p := players[i]
				if not p.is_alive():
					continue
				if i % 2 == (t / 33) % 2:
					p.health.health = 40.0
					p.controller.state.position = spots[(i + t / 99) % spots.size()]["at"]
				else:
					p.controller.state.position = homes[i]
		if t % 99 == 50:
			var _made := game.drops.on_kill(homes[(t / 99) % homes.size()], true, game.current_tick(), 900 + t)
		game.tick({})
		var row := str(game.drops.packs_available())
		for p in players:
			row += var_to_str([p.health.health, p.health.alive, p.controller.state.position])
		trace.append(row)
		if t % 8 == 0:
			await get_tree().physics_frame
	var named: bool = game._native_tick_on and game._native_tick.state_holds(game._roster_gen) \
		and game.drops.takers_in(game._native_tick.state, game.current_tick()) != null
	var out := {"trace": trace, "events": events, "taken": taken[0], "returned": returned[0], "named": named,
		"waits": game.drops.field._waits != null}
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out

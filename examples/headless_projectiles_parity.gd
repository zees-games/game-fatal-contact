extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcProjectileRows := preload("../game/fc_projectile_rows.gd")

## `sv_native_projectiles`: rockets and grenades flown in gs-sim (GSSimFlights) keep the script loop's positions, velocities,
## ages, rests, bounces, detonations and the health they leave, bit for bit every tick. Fails without the library's class.

const TICK_RATE := 66
const PLAYERS := 6
const TICKS := 396
const SEED := 7171

const SECTIONS := 1
const CHECKS := 7


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: projectiles flown in gs-sim fly the script's flights")
	var built := ClassDB.class_exists(FcProjectileRows.CLASS) and ClassDB.class_get_integer_constant(FcProjectileRows.CLASS, &"API") == FcProjectileRows.API
	_check(built, "the library has GSSimFlights at API %d" % FcProjectileRows.API)
	var was := FcProjectileRows.enabled
	FcProjectileRows.enabled = false
	var script := await _play()
	FcProjectileRows.enabled = true
	var native := await _play()
	FcProjectileRows.enabled = was
	var lane: PackedStringArray = script["trace"]
	var other: PackedStringArray = native["trace"]
	_check(not script["rows"] and native["rows"], "rows flew them only with the switch on")
	_check(lane.size() == TICKS and other.size() == TICKS, "both flights were played", "%d and %d ticks" % [lane.size(), other.size()])
	_check(script["booms"] > 10, "projectiles went off (%d)" % script["booms"])
	_check(script["bounces"] > 0 and script["rests"] > 0, "some bounced (%d) and some came to rest (%d)" % [script["bounces"], script["rests"]])
	var first := -1
	for i in mini(lane.size(), other.size()):
		if lane[i] != other[i]:
			first = i
			break
	_check(first < 0, "every tick's flights and health are the script's", "first differing tick %d: %s | %s" % [first,
		lane[maxi(first, 0)] if not lane.is_empty() else "", other[maxi(first, 0)] if not other.is_empty() else ""])
	_check(script["events"] == native["events"], "detonations are the script's, in order", "%d and %d" % [script["events"].size(), native["events"].size()])
	_report_sections(1, 1, SECTIONS, CHECKS)


func _play() -> Dictionary:
	var game := FcGame.new()
	game.name = "Arena_flights_%d" % int(FcProjectileRows.enabled)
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
	var ids: Array[int] = []
	for i in PLAYERS:
		var made := game.add_player(100 + i, "P%d" % i)
		if made.ok:
			ids.append(100 + i)
	game.start(0)
	game.tick({})
	await get_tree().physics_frame
	var events := PackedStringArray()
	game.projectiles.detonated.connect(func(at: Vector3, spawn: GSWeaponSpawn) -> void:
		events.append("%d %s %s" % [game.current_tick(), spawn.id, var_to_str(at)]))
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var trace := PackedStringArray()
	var bounces := 0
	var rests := 0
	for t in TICKS:
		if t % 11 == 0 and t < TICKS - 100:
			var id: int = ids[(t / 11) % ids.size()]
			var player := game.player_for(id)
			var kind := (t / 11) % 3
			var spawn := GSWeaponSpawn.new()
			spawn.id = [&"frag", &"rocket", &"sticky"][kind]
			spawn.origin = player.muzzle_position() + Vector3(0.0, 0.5, 0.0)
			spawn.velocity = Vector3(rng.randf_range(-12.0, 12.0), rng.randf_range(-4.0, 6.0), rng.randf_range(-12.0, 12.0))
			spawn.gravity_scale = 0.0 if kind == 1 else 1.0
			spawn.radius = 0.1
			spawn.fuse_ticks = 0 if kind == 1 else 90 + rng.randi_range(0, 60)
			spawn.life_ticks = TICK_RATE * 4
			spawn.splash_radius = 4.0
			spawn.damage_type = game.combat.damage_type(&"blast")
			spawn.owner_entity = id
			spawn.tick = game.current_tick()
			spawn.meta = {&"sticks": kind == 2}
			game.projectiles.launch(spawn)
		game.tick({})
		var row := ""
		for f in game.projectiles.flying():
			row += var_to_str([f.position, f.velocity, f.age_ticks, f.resting, f.bounces])
			bounces += f.bounces
			rests += int(f.resting)
		for id in ids:
			var health := game.combat.health_of(id)
			row += var_to_str([health.health, health.armour, health.alive])
		trace.append(row)
		if t % 8 == 0:
			await get_tree().physics_frame
	var out := {"trace": trace, "events": events, "bounces": bounces, "rests": rests, "booms": events.size(),
		"rows": game.projectiles._rows != null}
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out

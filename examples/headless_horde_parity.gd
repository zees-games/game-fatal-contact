extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcHorde := preload("../game/fc_horde.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNpcs := preload("../game/fc_npcs.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcSideLoops := preload("../game/fc_side_loops.gd")

## `sv_native_horde` at 0 against 1: a horde among fighting bots plays the same both ways, and on every tick the native rows
## are the living players the script's walk finds, to the bit. A missing native class or an older addon fails.

const TICK_RATE := 66
const BOTS := 6
const SECONDS := 12.0

const SECTIONS := 2
const CHECKS := 13

var _entered := 0
var _completed := 0
var _games := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the horde's players, native rows against the script's walk")
	var was := FcSideLoops.horde
	_test_classes()
	await _test_horde()
	FcSideLoops.horde = was
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _test_classes() -> void:
	_entered += 1
	for cls: StringName in [&"GSSimPlayerState", &"GSSimLivingPlayers", &"GSSimDirectorStress"]:
		_check(ClassDB.class_exists(cls), "gs-sim has %s" % cls)
	_check(FcSideLoops.rows_marked(), "the motor marks its rows (gs_player_controller)")
	_check(GSAddonApi.build_level("gs_npc") >= 16, "gs-npc takes its candidates as rows")
	_check(GSAddonApi.build_level("gs_npc_ai_director") >= 5, "gs-npc-ai-director takes its players as rows")
	_completed += 1


func _arena() -> FcGame:
	_games += 1
	var game := FcGame.new()
	game.name = "Arena_horde_%d" % _games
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
	# Some ticks must have somebody dead: respawn at once is the default (8517bcdb).
	game.config.respawn_delay_sec = -1.0
	game.match_node.rules.respawn_delay_sec = game.mode.rules.respawn_delay_sec
	game.start(0)
	game.tick({})
	return game


## What the script's three walks read of the living players, in their order.
func _by_script(horde: FcHorde, players: Array[FcPlayer]) -> Array:
	horde._rebuild_candidates()
	var names: Array = []
	var raised := PackedVector3Array()
	var loudness := PackedFloat64Array()
	var feet := PackedVector3Array()
	var health := PackedFloat64Array()
	for candidate: GSNpcSenses.Candidate in horde._candidates:
		names.append(candidate.id)
		var _r := raised.append(candidate.position)
		var _l := loudness.append(candidate.loudness)
	for p in players:
		if p.is_alive():
			var _f := feet.append(p.controller.state.position)
			var _h := health.append(p.health.health / maxf(p.health.max_health, 1.0))
	return [names, raised, loudness, feet, health]


## {digests, used, apart (ticks whose rows were not the script's), missing (ticks without rows), dead, hurt, monsters}.
func _play(on: bool) -> Dictionary:
	FcSideLoops.horde = on
	var game := _arena()
	var players: Array[FcPlayer] = []
	var minds: Array = []
	for i in BOTS:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			minds.append(mind)
	var horde := FcHorde.new()
	horde.name = "Horde"
	horde.game = game
	horde.persist_heat = false
	game.add_child(horde)
	var built := horde.setup()
	var out := {"digests": PackedStringArray(), "used": 0, "apart": 0, "missing": 0, "dead": 0, "hurt": 0, "monsters": 0}
	if not built.ok:
		remove_child(game)
		game.queue_free()
		return out
	horde.enabled = true
	for i in 6:
		var _npc := horde.spawn_one(FcNpcs.GRUNT, horde.nav.points[(i * 7) % horde.nav.point_count()])
	await get_tree().physics_frame
	var digests := PackedStringArray()
	for tick_index in int(SECONDS * TICK_RATE):
		var commands := {}
		for i in players.size():
			commands[players[i].player_id] = FcBots.think(game, players[i], minds[i], game.current_tick(), float(TICK_RATE))
		game.tick(commands)
		var before := 0.0
		for p in players:
			before += p.health.health
		horde.tick(1.0 / float(TICK_RATE))
		var after := 0.0
		var row := PackedFloat64Array([horde.director.stress(), horde.director.party_travel(), float(horde.director.phase()), float(horde.count())])
		for p in players:
			after += p.health.health
			out.dead += int(not p.is_alive())
			var at: Vector3 = p.controller.state.position
			row.append_array([at.x, at.y, at.z, p.health.health])
		out.hurt += int(after < before)
		for npc in horde.spawner.all_npcs():
			var at := npc.position()
			row.append_array([at.x, at.y, at.z, npc.health])
		var _d := digests.append(row.to_byte_array().hex_encode().md5_text())
		if on:
			# Right after the monsters hurt somebody: the director's own moment.
			if horde._rows.note(game.state_table()):
				var living: Object = horde._rows._living
				var native := [living.names(), living.raised(), living.loudness(), living.positions(), living.health()]
				out.apart += int(native != _by_script(horde, players))
			else:
				out.missing += 1
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	out.digests = digests
	out.used = horde._rows.used
	out.monsters = horde.count()
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out


func _test_horde() -> void:
	_entered += 1
	var ticks := int(SECONDS * TICK_RATE)
	var script := await _play(false)
	var native := await _play(true)
	_check(script.digests.size() == ticks and script.monsters > 0, "the horde was played (%d ticks, %d monsters)" % [script.digests.size(), script.monsters])
	_check(script.hurt > 0 and script.dead > 0, "monsters hurt players, and some ticks had one dead (%d, %d)" % [script.hurt, script.dead])
	_check(script.used == 0, "sv_native_horde 0: the script walks")
	_check(native.used == ticks, "sv_native_horde 1: every tick took the rows", "%d of %d" % [native.used, ticks])
	_check(native.missing == 0, "the rows are up to date after the monsters' tick too", "%d ticks without" % native.missing)
	_check(native.apart == 0 and native.used > 0, "the rows are the script's living players to the bit", "%d ticks differ" % native.apart)
	_check(native.digests == script.digests, "players, monsters, stress and phase are the script's on every tick", "first differing tick %d" % _first_diff(script.digests, native.digests))
	_completed += 1


func _first_diff(a: PackedStringArray, b: PackedStringArray) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())

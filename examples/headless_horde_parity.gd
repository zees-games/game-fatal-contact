extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcHorde := preload("../game/fc_horde.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNpcs := preload("../game/fc_npcs.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcSideLoops := preload("../game/fc_side_loops.gd")

## A horde among fighting bots: on every tick the native rows it perceives, learns from and reports are the living players
## this suite finds by asking each one, to the bit. A missing native class or an older addon fails.

const TICK_RATE := 66
const BOTS := 6
const SECONDS := 12.0

const SECTIONS := 2
const CHECKS := 11

var _entered := 0
var _completed := 0
var _games := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the horde's players, native rows against each player asked")
	_test_classes()
	await _test_horde()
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


## The living players, each asked: id, chest, how far it is heard, feet and share of health.
func _asked(players: Array[FcPlayer]) -> Array:
	var names: Array = []
	var raised := PackedVector3Array()
	var loudness := PackedFloat64Array()
	var feet := PackedVector3Array()
	var health := PackedFloat64Array()
	for p in players:
		if not p.is_alive():
			continue
		var state: GSFpsState = p.controller.state
		var speed: float = state.horizontal_speed()
		var loud := 0.0 if speed < 0.5 else lerpf(4.0, 18.0, clampf(speed / 9.0, 0.0, 1.0))
		if state.is_crouched():
			loud *= 0.4
		names.append(StringName(str(p.player_id)))
		var _r := raised.append(state.position + Vector3(0.0, 0.9, 0.0))
		var _l := loudness.append(loud)
		var _f := feet.append(state.position)
		var _h := health.append(p.health.health / maxf(p.health.max_health, 1.0))
	return [names, raised, loudness, feet, health]


## {ticks, used, apart (ticks whose rows were not the players'), missing (ticks without rows), dead, hurt, monsters}.
func _play() -> Dictionary:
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
	var out := {"ticks": 0, "used": 0, "apart": 0, "missing": 0, "dead": 0, "hurt": 0, "monsters": 0}
	if not built.ok:
		remove_child(game)
		game.queue_free()
		return out
	horde.enabled = true
	for i in 6:
		var _npc := horde.spawn_one(FcNpcs.GRUNT, horde.nav.points[(i * 7) % horde.nav.point_count()])
	await get_tree().physics_frame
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
		for p in players:
			after += p.health.health
			out.dead += int(not p.is_alive())
		out.hurt += int(after < before)
		out.ticks += 1
		# Right after the monsters hurt somebody: the director's own moment.
		if horde._rows.note(game.state_table()):
			var living: Object = horde._rows._living
			var native := [living.names(), living.raised(), living.loudness(), living.positions(), living.health()]
			out.apart += int(native != _asked(players))
		else:
			out.missing += 1
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	out.used = horde._rows.used
	out.monsters = horde.count()
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out


func _test_horde() -> void:
	_entered += 1
	var ticks := int(SECONDS * TICK_RATE)
	var out := await _play()
	_check(out.ticks == ticks and out.monsters > 0, "the horde was played (%d ticks, %d monsters)" % [out.ticks, out.monsters])
	_check(out.hurt > 0 and out.dead > 0, "monsters hurt players, and some ticks had one dead (%d, %d)" % [out.hurt, out.dead])
	_check(out.used == ticks, "every tick took the rows", "%d of %d" % [out.used, ticks])
	_check(out.missing == 0, "the rows are up to date after the monsters' tick too", "%d ticks without" % out.missing)
	_check(out.apart == 0 and out.used > 0, "the rows are the living players to the bit", "%d ticks differ" % out.apart)
	_completed += 1

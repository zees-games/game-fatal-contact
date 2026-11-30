extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcBotCoast := preload("../game/fc_bot_coast.gd")
const FcBotContacts := preload("../game/fc_bot_contacts.gd")
const FcBotThreads := preload("../game/fc_bot_threads.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

## `bot_native_resident`: the bots' contact table kept in gs-sim from tick to tick (`GSSimBotContacts.fill_resident`, only
## changed rows worked out again) and weapon rows kept by arsenal revision play the same seeded match as a fresh table and
## every weapon row read every tick: the same bot commands and player states every tick, through joins, a leave in the
## middle of the roster, deaths, respawns and weapon swaps. A verify play fills a fresh table beside the resident one and
## reads every weapon row again, and counts what differs. Without the library only the fresh lane runs, and the suite says so.
## `bot_native_setup`: the same match through the server's batched begin ([method FcBotThreads.think_all]) with the thinking
## bots' views set up in one gs-sim call (`GSSimBotContacts.setup_views`) plays as the script's bot-by-bot `think_setup`: the
## same commands, states, teleport flags, last positions and the views each brain was handed, every tick; and the brain
## steps gs-sim's plan names (`GSSimBotContacts.setup_plan`: brain registered, settings synced, objective role) leave the same
## brain map, settings revisions, personas and roles every tick as the script taking every step.

const TICK_RATE := 66
const BOTS := 12
const SECONDS := 4.0
const MAP := &"cp-orange-x3"

const SECTIONS := 2
const CHECKS := 12

var _entered := 0
var _completed := 0
## Whether [method _play] drives the bots through [method FcBotThreads.think_all] and digests their setup too.
var _batched := false


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the bots' resident contact table plays the fresh table's match to the bit")
	var native := ClassDB.class_exists(&"GSSimBotContacts") and ClassDB.class_has_method(&"GSSimBotContacts", &"fill_resident")
	if not native:
		print("gs-sim has no GSSimBotContacts.fill_resident: only the fresh table is exercised")
	var def: Variant = FcMap.by_id(MAP) if FcImportedMaps.has(MAP) else null
	if def == null:
		print("absent here: %s; playing the built-in box map" % MAP)
		def = FcMap.dm_box()
	_entered += 1
	var was := FcBotContacts.resident
	FcBotContacts.resident = false
	var fresh := await _play(def)
	FcBotContacts.resident = true
	FcBotContacts.verify = true
	var verify := await _play(def)
	FcBotContacts.verify = false
	var kept := await _play(def)
	FcBotContacts.resident = was
	var ticks := int(SECONDS * TICK_RATE)
	_check(fresh[0].size() == ticks, "the match was played (%d ticks)" % fresh[0].size())
	_check(fresh[2] == 0, "with the cvar off no table was resident (%d ticks)" % fresh[2])
	for run: Array in [verify, kept]:
		var first := -1
		for i in mini(fresh[0].size(), run[0].size()):
			if fresh[0][i] != run[0][i]:
				first = i
				break
		_check(first == -1 and run[0].size() == fresh[0].size(), "%s: every tick's bot commands and states are the fresh table's" % run[1],
			"first differing tick %d" % first)
	if native:
		_check(verify[5] > 0 and verify[6] == 0, "verified ticks agree with a fresh table and fresh weapon rows (%d checked, %d differ)" % [verify[5], verify[6]])
		_check(kept[2] > 0 and kept[3] > 0, "gs-sim kept rows (%d resident ticks, %d rows kept, %d written)" % [kept[2], kept[3], kept[4]])
		_check(kept[7] > 0, "weapon rows were kept by arsenal revision (%d)" % kept[7])
	else:
		_check(true, "no library: the verify play is not checked")
		_check(true, "no library: kept rows are not checked")
		_check(true, "no library: kept weapon rows are not checked")
	_completed += 1
	_entered += 1
	var setup_was := FcBotContacts.setup
	var setup_native := native and ClassDB.class_has_method(&"GSSimBotContacts", &"setup_views") \
			and ClassDB.class_has_method(&"GSSimBotContacts", &"fill_resident_parts")
	var plan_native := setup_native and ClassDB.class_has_method(&"GSSimBotContacts", &"setup_plan")
	if not setup_native:
		print("gs-sim has no GSSimBotContacts.setup_views: only the script setup is exercised")
	_batched = true
	FcBotContacts.resident = true
	FcBotContacts.setup = false
	var scripted := await _play(def)
	FcBotContacts.setup = true
	var set_up := await _play(def)
	_batched = false
	FcBotContacts.setup = setup_was
	FcBotContacts.resident = was
	_check(scripted[8] == 0, "with bot_native_setup off no bot was set up in gs-sim (%d)" % scripted[8])
	var first_setup := -1
	for i in mini(scripted[0].size(), set_up[0].size()):
		if scripted[0][i] != set_up[0][i]:
			first_setup = i
			break
	_check(first_setup == -1 and set_up[0].size() == scripted[0].size() and scripted[0].size() == ticks,
		"batched setup: every tick's commands, states, teleports, last positions, handed views, brain map, settings, personas and roles are the script's",
		"first differing tick %d" % first_setup)
	if setup_native:
		_check(set_up[8] > 0, "gs-sim set up the thinking bots' views (%d bot ticks)" % set_up[8])
		_check(set_up[9] > 0, "the resident table was filled from heads and state columns (%d ticks)" % set_up[9])
	else:
		_check(true, "no library: gs-sim setup is not checked")
		_check(true, "no library: the parts fill is not checked")
	if plan_native:
		_check(scripted[10] == 0 and set_up[10] > 0, "gs-sim planned the thinking bots' brain steps only when on (%d off, %d on)" % [scripted[10], set_up[10]])
	else:
		_check(true, "no library: the brain step plan is not checked")
	_completed += 1
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## Kills [param victim] by [param killer] as a lethal bullet.
func _kill(game: FcGame, killer: int, victim: int) -> void:
	var health: Variant = game.combat.health_of(victim)
	if health == null or not health.alive:
		return
	var type := GSDamageType.new()
	type.id = &"bullet"
	health.invulnerable_until_tick = -1
	var damage := GSDamage.make(killer, victim, health.health + health.armour + 50.0, type)
	damage.tick = game.current_tick()
	var applied: Variant = health.apply(damage)
	if applied != null and applied.lethal:
		game.combat.entity_killed.emit(victim, applied)


## Each player's state after the tick (position, velocity, view, alive, magazine) appended to [param row].
func _state_row(players: Array[FcPlayer], row: PackedFloat64Array) -> void:
	for p: FcPlayer in players:
		var s: GSFpsState = p.controller.state if p.controller != null else null
		if s != null:
			row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch])
		var slot: GSWeaponSlot = p.arsenal.current() if p.arsenal != null else null
		row.append_array([1.0 if p.is_alive() else 0.0, slot.magazine if slot != null else -1.0])


## One match: [per-tick digests, name, resident ticks, rows kept, rows written, verified, mismatches, weapon rows kept, bots set up
## in gs-sim, parts ticks, bots planned]. With [member _batched] the bots think through [method FcBotThreads.think_all] and each
## tick's digest also holds every mind's teleport flag, last position, the view its brain was handed, whether the world's brain
## map holds its brain, its settings' revision, its persona and its objective role.
func _play(def: Variant) -> Array:
	var game := FcGame.new()
	game.name = "Arena_resident_%d" % (1 if FcBotContacts.resident else 0)
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var _setup := game.setup(def)
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	var players: Array[FcPlayer] = []
	var minds: Array[FcBots.Mind] = []
	for i in BOTS:
		_join(game, players, minds, 100 + i)
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	var counts0 := [FcBotContacts.resident_ticks, FcBotContacts.resident_kept, FcBotContacts.resident_wrote,
		FcBotContacts.verified, FcBotContacts.mismatches, FcBotContacts.arm_rows_kept, FcBotContacts.setup_bots, FcBotContacts.parts_ticks, FcBotCoast.planned]
	var digests := PackedStringArray()
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		match tick_index:
			30:
				_join(game, players, minds, 200)
			60, 180:
				_kill(game, players[0].player_id, players[2].player_id)
				_kill(game, players[3].player_id, players[1].player_id)
			90, 200:
				for k: int in [3, 4, 7]:
					if players[k].arsenal != null:
						players[k].arsenal.select_next(tick)
			120:
				game.respawn_player(players[2].player_id)
				game.respawn_player(players[1].player_id)
			150:
				game.remove_player(players[5].player_id)
				players.remove_at(5)
				minds.remove_at(5)
			220:
				_join(game, players, minds, 201)
				game.respawn_player(players[2].player_id)
		var commands := {}
		var said := PackedStringArray()
		var row := PackedFloat64Array()
		if _batched:
			var all := FcBotThreads.think_all(game, players, minds, tick, float(TICK_RATE))
			for i in players.size():
				commands[players[i].player_id] = all[i]
				said.append(var_to_str(all[i]))
				var mind: FcBots.Mind = minds[i]
				row.append_array([1.0 if mind.teleported else 0.0, mind.last_position.x, mind.last_position.y, mind.last_position.z])
				var me := mind.t_me
				if me != null:
					row.append_array([me.view_yaw, me.view_pitch, me.position.x, me.position.y, me.position.z, me.health, me.team])
				said.append(_brain_digest(game, players[i].player_id, mind))
		else:
			for i in players.size():
				var command: Variant = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
				commands[players[i].player_id] = command
				said.append(var_to_str(command))
		game.tick(commands)
		_state_row(players, row)
		digests.append((row.to_byte_array().hex_encode() + "|".join(said)).md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var out := [digests, "batched play" if _batched else "verify play" if FcBotContacts.verify else "resident play" if FcBotContacts.resident else "fresh play",
		FcBotContacts.resident_ticks - counts0[0], FcBotContacts.resident_kept - counts0[1], FcBotContacts.resident_wrote - counts0[2],
		FcBotContacts.verified - counts0[3], FcBotContacts.mismatches - counts0[4], FcBotContacts.arm_rows_kept - counts0[5],
		FcBotContacts.setup_bots - counts0[6], FcBotContacts.parts_ticks - counts0[7], FcBotCoast.planned - counts0[8]]
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out


func _join(game: FcGame, players: Array[FcPlayer], minds: Array[FcBots.Mind], id: int) -> void:
	var made := game.add_player(id, "Bot%d" % id)
	if made.ok:
		players.append(made.value)
		var mind := FcBots.Mind.new()
		mind.seed = id
		minds.append(mind)


## The brain steps' outputs for bot [param id]: whether the world's brain map holds [param mind]'s brain, its settings'
## revision, its persona and its objective role.
func _brain_digest(game: FcGame, id: int, mind: FcBots.Mind) -> String:
	var world := FcBots.world_for(game)
	var held: Variant = world.brains.get(id, null)
	var role: StringName = world.objective.role_of(id) if world.objective != null else &"-"
	return "%s:%s:%d:%s:%s" % [held != null, held == mind.brain, mind.settings.revision if mind.settings != null else -1,
		mind.persona.id if mind.persona != null else &"-", role]

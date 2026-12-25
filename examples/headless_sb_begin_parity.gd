extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcBotCoast := preload("../game/fc_bot_coast.gd")
const FcBotContacts := preload("../game/fc_bot_contacts.gd")
const FcBotThinkAll := preload("../game/fc_bot_think_all.gd")
const FcBotThreads := preload("../game/fc_bot_threads.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

## `bot_native_resident` (the contact table kept in gs-sim), `bot_native_setup` (the batched begin, views and brain plan in
## gs-sim) and `bot_native_gather` (the contact rows and weapon rows gathered in one gs-sim call) each play the same seeded match as the script path: commands, states, views and brain map equal every tick through
## joins, leaves, deaths, respawns and swaps (docs/native-server-tick.md). Without the library only the script lane runs.

const TICK_RATE := 66
const BOTS := 12
const SECONDS := 4.0
const MAP := &"cp-orange-x3"

const SECTIONS := 3
const CHECKS := 18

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
	var ticks := int(SECONDS * TICK_RATE)
	await _resident_section(def, native, ticks)
	var setup_native := await _setup_section(def, native, ticks)
	await _gather_section(def, setup_native, ticks)
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## Section 1: `bot_native_resident` off, on with `verify`, and on.
func _resident_section(def: Variant, native: bool, ticks: int) -> void:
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


## Section 2: `bot_native_setup` off and on, batched; whether the library has the setup calls.
func _setup_section(def: Variant, native: bool, ticks: int) -> bool:
	var was := FcBotContacts.resident
	_entered += 1
	var setup_was := FcBotContacts.setup
	var setup_native := native and ClassDB.class_has_method(&"GSSimBotContacts", &"setup_views") \
			and ClassDB.class_has_method(&"GSSimBotContacts", &"fill_resident_parts")
	var plan_native := setup_native and ClassDB.class_has_method(&"GSSimBotContacts", &"setup_plan")
	if not setup_native:
		print("gs-sim has no GSSimBotContacts.setup_views: only the script setup is exercised")
	else:
		print("turned rows written by ", "gs-sim" if ClassDB.class_has_method(&"GSSimBotContacts", &"turns_rows") else "script")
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
	return setup_native


## Section 3: `bot_native_gather` off, on with `verify`, and on, batched with the setup on.
func _gather_section(def: Variant, setup_native: bool, ticks: int) -> void:
	var was := FcBotContacts.resident
	var setup_was := FcBotContacts.setup
	_entered += 1
	var gather_was := FcBotContacts.gather
	var gather_native := setup_native and ClassDB.class_has_method(&"GSSimBotContacts", &"gather")
	if not gather_native:
		print("gs-sim has no GSSimBotContacts.gather: only the script gather is exercised")
	_batched = true
	FcBotContacts.resident = true
	FcBotContacts.setup = true
	FcBotContacts.gather = false
	# bot_native_think_all decides for every bot before anybody asks for a shot speed: the plays that count those go without it.
	var all_was := FcBotThinkAll.on
	FcBotThinkAll.on = false
	var looped := await _play(def)
	FcBotContacts.gather = true
	FcBotContacts.verify = true
	var gathered_verify := await _play(def)
	FcBotContacts.verify = false
	var gathered := await _play(def)
	FcBotThinkAll.on = all_was
	var shipped := await _play(def)
	_batched = false
	FcBotContacts.gather = gather_was
	FcBotContacts.setup = setup_was
	FcBotContacts.resident = was
	_check(looped[11] == 0, "with bot_native_gather off no tick was gathered in gs-sim (%d)" % looped[11])
	for k in 2:
		var run: Array = gathered_verify if k == 0 else gathered
		var first_gather := -1
		for i in mini(looped[0].size(), run[0].size()):
			if looped[0][i] != run[0][i]:
				first_gather = i
				break
		_check(first_gather == -1 and run[0].size() == looped[0].size() and looped[0].size() == ticks,
			"native gather (%s): every tick's commands, states, views and brain map are the script gather's" % ("verified" if k == 0 else "kept"),
			"first differing tick %d" % first_gather)
	if gather_native:
		_check(gathered[11] > 0 and gathered_verify[5] > 0 and gathered_verify[6] == 0,
			"gs-sim gathered the rows (%d ticks) and they equal the script's records and weapon rows (%d checked, %d differ)" % [gathered[11], gathered_verify[5], gathered_verify[6]])
		_check(looped[12] == 0 and gathered[12] > 0 and gathered[13] > 0 and gathered_verify[12] > 0,
			"bot_native_proj: shot speeds came from the moved rows only when gathered (%d ticks off, %d on, %d kept; equal to every gun under verify, counted above)" % [looped[12], gathered[12], gathered[13]])
	else:
		_check(true, "no library: the native gather is not checked")
		_check(looped[12] == 0 and gathered[12] == 0, "no library: no shot speeds came from moved rows (%d, %d)" % [looped[12], gathered[12]])
	# With every bot decided there nobody is left to ask for a shot speed; a bot the call left out would, and count.
	_check(shipped[0] == looped[0] and (not gather_native or not FcBotThinkAll.ready() or (shipped[11] > 0 and shipped[12] == 0)),
		"as shipped (bot_native_think_all) every tick is the same and no bot was left to the script's think (%d ticks of rows, %d asked)" % [shipped[11], shipped[12]])
	_completed += 1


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


## One match: [per-tick digests, name, resident ticks, rows kept, rows written, verified, mismatches, weapon rows kept, bots set up in gs-sim, parts
## ticks, bots planned, ticks gathered, ticks whose shot speeds came from the moved rows, players' speeds kept]. Batched ([member _batched]) digests
## also hold each mind's teleport flag, last position, handed view, brain-map entry, settings revision, persona and objective role.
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
		FcBotContacts.verified, FcBotContacts.mismatches, FcBotContacts.arm_rows_kept, FcBotContacts.setup_bots, FcBotContacts.parts_ticks, FcBotCoast.planned, FcBotContacts.gathered,
		FcBotContacts.proj_ticks, FcBotContacts.proj_kept]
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
		FcBotContacts.setup_bots - counts0[6], FcBotContacts.parts_ticks - counts0[7], FcBotCoast.planned - counts0[8], FcBotContacts.gathered - counts0[9],
		FcBotContacts.proj_ticks - counts0[10], FcBotContacts.proj_kept - counts0[11]]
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


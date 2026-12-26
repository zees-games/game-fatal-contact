extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcBotArms := preload("../game/fc_bot_arms.gd")
const FcBotContacts := preload("../game/fc_bot_contacts.gd")
const FcBotThreads := preload("../game/fc_bot_threads.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

## `bot_typed_loadout`, `bot_native_tier_rows` and the near cells built only when read: every live arsenal and tier table read both
## ways each tick, and the same seeded match (20 bots and a person, above the think tiers' 16) played with each switch off and on.

const TICK_RATE := 66
const BOTS := 20
const PERSON := 7
const SECONDS := 5.0
const MAP := &"cp-orange-x3"
const WARM_FRAMES := 3000

const SECTIONS := 2
const CHECKS := 8

var _entered := 0
var _completed := 0
## What [method _compare] counted: loadouts equal, loadouts read, tier tables equal, tier tables read, and
## of those the ones with a live person's eyes and a live bot in them (the person dies now and then).
var _seen := PackedInt32Array([0, 0, 0, 0, 0])
## The first tick whose rows differed, and which of them; empty while none did.
var _odd := ""


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the bots' typed loadouts, native tier rows and near cells play the script's match to the bit")
	var def: Variant = FcMap.by_id(MAP) if FcImportedMaps.has(MAP) else null
	if def == null:
		print("absent here: %s; playing the built-in box map" % MAP)
		def = FcMap.dm_box()
	var native := ClassDB.class_exists(&"GSSimBotContacts") and ClassDB.class_has_method(&"GSSimBotContacts", &"world_rows")
	_set_all(false)
	var tiers_before := FcBotContacts.tiers_read
	var arms_before := FcBotArms.read
	var script := await _play(def, false)
	_entered += 1
	_check(script.size() == int(SECONDS * TICK_RATE) and FcBots.tiers.applies(BOTS + 1), "the script match was played with think tiers on (%d ticks)" % script.size())
	_check(FcBotContacts.tiers_read == tiers_before and FcBotArms.read == arms_before, "with the switches off nothing was read the new way")
	_completed += 1
	_entered += 1
	FcBotArms.enabled = true
	_dbg_first = _dbg_rows.duplicate()
	_dbg_rows.clear()
	_same(script, await _play(def, false), "bot_typed_loadout")
	_check(FcBotArms.read > arms_before, "and its loadouts were read typed (%d)" % (FcBotArms.read - arms_before))
	_set_all(true)
	_same(script, await _play(def, false), "every switch on")
	if native:
		_check(FcBotContacts.tiers_read > tiers_before, "and gs-sim read the tier rows (%d ticks)" % (FcBotContacts.tiers_read - tiers_before))
	else:
		_check(FcBotContacts.tiers_read == tiers_before, "no library: the script read the tier rows")
	await _play(def, true)
	_check(_seen[1] > 0 and _seen[0] == _seen[1], "every arsenal's typed loadout is the generic reader's to the bit (%d of %d)" % [_seen[0], _seen[1]])
	_check(_seen[2] == _seen[3] and (_seen[4] > 0 or not native), "gs-sim's tier rows are the script's of the same table to the bit (%d of %d, %d with people and bots in them) %s" % [_seen[2], _seen[3], _seen[4], _odd])
	_completed += 1
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _set_all(on: bool) -> void:
	FcBotArms.enabled = on
	FcBotContacts.native_tiers = on
	FcBots.near_when_read = on


func _same(script: PackedStringArray, run: PackedStringArray, what: String) -> void:
	var first := -1
	for i in mini(script.size(), run.size()):
		if script[i] != run[i]:
			first = i
			break
	if first >= 0:
		_dbg_diff(what, first)
	_dbg_rows.clear()
	_check(first == -1 and run.size() == script.size(), "%s: every tick's commands and states are the script's" % what, "first differing tick %d" % first)


var _dbg_rows: Array = []
var _dbg_first: Array = []


func _dbg_diff(what: String, at: int) -> void:
	var a: Array = _dbg_first[at]
	var b: Array = _dbg_rows[at]
	for i in (a[0] as PackedFloat64Array).size():
		if a[0][i] != b[0][i]:
			print("    DBGN ", what, " row col ", i, " player ", i / 10, " field ", i % 10, " script ", a[0][i], " run ", b[0][i])
			break
	for i in (a[1] as PackedStringArray).size():
		if a[1][i] != b[1][i]:
			var x: String = a[1][i]
			var y: String = b[1][i]
			var k := 0
			while k < mini(x.length(), y.length()) and x[k] == y[k]:
				k += 1
			print("    DBGN ", what, " cmd player ", i, " script ...", x.substr(maxi(0, k - 120), 260).replace("\n", " "), " || run ...", y.substr(maxi(0, k - 120), 260).replace("\n", " "))
			break


## One match's per-tick digests; with [param compare], each tick's loadouts and tier rows are read both ways after the think.
func _play(def: Variant, compare: bool) -> PackedStringArray:
	var game := FcGame.new()
	game.name = "Arena_bot_state"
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
		var made := game.add_player(100 + i, "Bot%d" % i)
		players.append(made.value)
		var mind := FcBots.Mind.new()
		mind.seed = 100 + i
		minds.append(mind)
	var person: FcPlayer = game.add_player(PERSON, "Person").value
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	# The imported map's mesh bakes and joins in wall-clock slices: a match started before it is done has bots with no
	# route for however long this box took, and is not the next match's to compare with.
	var frames := 0
	while not FcBots.world_for(game).warm() and frames < WARM_FRAMES:
		frames += 1
		await get_tree().physics_frame
	if frames == WARM_FRAMES:
		push_error("the bots' routes never got ready")
	var digests := PackedStringArray()
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		if tick_index % 90 == 60:
			for k in 6:
				if players[k].arsenal != null:
					players[k].arsenal.select_next(tick)
		var commands := {}
		var said := PackedStringArray()
		var all := FcBotThreads.think_all(game, players, minds, tick, float(TICK_RATE))
		for i in players.size():
			commands[players[i].player_id] = all[i]
			said.append(var_to_str(all[i]))
		if compare:
			_compare(FcBots.world_for(game), game.players())
		game.tick(commands)
		var row := PackedFloat64Array()
		for p: FcPlayer in game.players():
			var s: GSFpsState = p.controller.state if p.controller != null else null
			if s != null:
				row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch])
			var slot: GSWeaponSlot = p.arsenal.current() if p.arsenal != null else null
			row.append_array([1.0 if p.is_alive() else 0.0, slot.magazine if slot != null else -1.0])
		_dbg_rows.append([row, said.duplicate()])
		digests.append((row.to_byte_array().hex_encode() + "|".join(said)).md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	_check_person(person)
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return digests


## The person is a player like any other but thinks nothing: with none the tier rows would hold no eyes.
func _check_person(person: FcPlayer) -> void:
	if person == null or person.controller == null:
		push_error("the match had no person in it")


func _compare(world: Object, players: Array[FcPlayer]) -> void:
	for p: FcPlayer in players:
		if p.arsenal == null:
			continue
		var rated: Dictionary[Object, float] = {}
		_seen[1] += 1
		if var_to_bytes(FcBotArms.loadout_of(p.arsenal, rated)) == var_to_bytes(GSBotArms.loadout_of(p.arsenal)):
			_seen[0] += 1
	var contacts: Object = world.get(&"_native_contacts")
	var table: GSBotContactTable = world.call(&"table")
	var brains: Dictionary[int, GSBotBrain] = world.get(&"brains")
	if table == null or not contacts.call(&"read_tier_rows", brains, world.get(&"_tick")):
		return
	_seen[3] += 1
	# To bytes before the script fills the same arrays in place.
	var read := var_to_bytes([FcBotContacts.tier_eyes, FcBotContacts.tier_looks, FcBotContacts.tier_ids, FcBotContacts.tier_at])
	FcBotContacts.tier_rows(table, [], brains, true)
	var script := var_to_bytes([FcBotContacts.tier_eyes, FcBotContacts.tier_looks, FcBotContacts.tier_ids, FcBotContacts.tier_at])
	if not FcBotContacts.tier_eyes.is_empty() and not FcBotContacts.tier_ids.is_empty():
		_seen[4] += 1
	if read == script:
		_seen[2] += 1
	elif _odd == "":
		_odd = "tick %s: gs-sim %s, script %s" % [world.get(&"_tick"), bytes_to_var(read), bytes_to_var(script)]

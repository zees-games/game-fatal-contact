extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcBotLoadouts := preload("../game/fc_bot_loadouts.gd")
const FcContent := preload("../game/fc_content.gd")
const FcGame := preload("../game/fc_game.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcMap := preload("../maps/fc_map.gd")

## Every weapon a bot can be dealt: each is in a role's pool (or excluded here, with why), its kit attachments fit,
## and a bot holding it hurts a target and reloads, or throws it. Ends in one bot match printing which weapons fired.
## The WW2 pack is counted when it is installed. [codeblock]
## ./game.sh test headless_bot_arms [/codeblock]

const TICK_RATE := 64
const SHOOTER := FcGame.BOT_SESSION_BASE + 1
const TARGET := 7
const WW2 := "fc_weapons_ww2"
## Weapon id -> why no bot role deals it.
const EXCLUDED := {}
## Sim seconds a gun has to hurt the target and finish a reload; a throw has to leave the hand and go off.
const FcBotThreads := preload("../game/fc_bot_threads.gd")
const GUN_SECONDS := 20.0
const THROW_SECONDS := 9.0
const MATCH_BOTS := 24
const MATCH_SECONDS := 90.0
const SECTIONS := 4
const CHECKS := 9

var _entered := 0
var _completed := 0
var _game: FcGame = null
var _pool := FcBotLoadouts.new()
var _launched := 0
var _detonated := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact headless bot arms")
	var packs_were: Array = FcContent.Roles.force_packs
	FcContent.Roles.force_packs = [WW2]
	FcContent.Roles.clear()
	FcContent.Roles.ensure()
	print("  WW2 pack %s" % ("on" if FcContent.Roles.packs.has(WW2) else "not installed: its weapons are not counted"))
	FcBotLoadouts.mode = FcBotLoadouts.ALL
	FcBotLoadouts.seed = 0
	var _n := _pool.load_from()
	_coverage()
	await _lane()
	_fittings()
	await _each_weapon()
	_free()
	await _match()
	FcContent.Roles.force_packs = packs_were
	FcContent.Roles.clear()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## Weapon id -> [kit, loadout slot] of the first pool that deals it.
func _dealt() -> Dictionary:
	var out := {}
	for kit in _pool.kits:
		for slot: StringName in kit.items:
			if slot == &"gear":
				continue
			for item: StringName in kit.pools.get(slot, [kit.items[slot]]):
				var id := FcContent.Roles.stand_in(item)
				if not out.has(id):
					out[id] = [kit, slot]
	return out


func _coverage() -> void:
	_section("every weapon is in a role's pool, or excluded with a reason")
	var catalogue := FcContent.weapon_catalogue()
	var dealt := _dealt()
	var missing: Array[String] = []
	var total := 0
	for def in FcContent.weapons():
		total += 1
		if not dealt.has(def.id) and not EXCLUDED.has(def.id):
			missing.append(String(def.id))
	var stale: Array[String] = []
	for id: StringName in EXCLUDED:
		if dealt.has(id) or not catalogue.has(id):
			stale.append(String(id))
	print("  %d weapons, %d in a pool, %d excluded, %d kits" % [total, dealt.size(), EXCLUDED.size(), _pool.kits.size()])
	_check(missing.is_empty(), "no weapon is left out", ", ".join(missing))
	_check(stale.is_empty(), "no exclusion is stale", ", ".join(stale))
	_done()


func _lane() -> void:
	_game = _boot()
	var map := FcMap.new()
	map.id = &"arms_lane"
	map.display_name = "arms_lane"
	map.extent = 150.0
	map.wall_height = 8.0
	var _p: RefCounted = map.add_perimeter()
	var _s1: RefCounted = map.add_spawn(Transform3D(Basis(), Vector3(0.0, 0.05, 0.0)))
	var _s2: RefCounted = map.add_spawn(Transform3D(Basis(), Vector3(5.0, 0.05, 0.0)))
	_check(_game.setup(map).ok, "the game sets up on a flat lane")
	_game.match_node.rules.warmup_sec = 0.0
	_game.match_node.rules.countdown_sec = 0.0
	var _a := _game.add_player(SHOOTER, "Bot")
	var _b := _game.add_player(TARGET, "Target")
	_game.start(0)
	_game.tick({})
	_game.projectiles.launched.connect(func(_s: GSWeaponSpawn) -> void: _launched += 1)
	_game.projectiles.detonated.connect(func(_at: Vector3, _s: GSWeaponSpawn) -> void: _detonated += 1)
	await get_tree().physics_frame


## A kit holding [param item] in [param slot] and nothing else of [param kit] but that weapon's attachments, given to the shooter.
func _give(kit: FcBotLoadouts.Kit, slot: StringName, item: StringName) -> int:
	var only := FcBotLoadouts.Kit.new()
	only.id = kit.id
	only.items = {slot: item}
	if kit.attachments.has(String(item)):
		only.attachments = {String(item): kit.attachments[String(item)]}
	var one := FcBotLoadouts.new()
	one.kits.assign([only])
	_game.bot_loadouts = one
	var bot := _game.player_for(SHOOTER)
	var _given := _game._give_bot_loadout(bot)
	# Without the mark the bot keeps the gun it is handed instead of choosing another.
	bot.remove_meta(&"bot_loadout")
	var want := FcContent.Roles.stand_in(item)
	for at in bot.arsenal.slots():
		var held := bot.arsenal.slot_at(at)
		if held != null and held.id() == want:
			return at
	return 0


func _fittings() -> void:
	_section("a kit's attachments are accepted by the guns it names")
	var refused: Array[String] = []
	var checked := 0
	for kit in _pool.kits:
		for gun: Variant in kit.attachments:
			var item := StringName(str(gun))
			var in_slot := &""
			for slot: StringName in kit.items:
				if kit.pools.get(slot, [kit.items[slot]]).has(item):
					in_slot = slot
			if not FcContent.weapon_catalogue().has(FcContent.Roles.stand_in(item)) or FcContent.Roles.stand_in(item) != item:
				continue
			if in_slot == &"":
				refused.append("%s fits %s, which it does not deal" % [kit.id, gun])
				continue
			var at := _give(kit, in_slot, item)
			if at == 0:
				refused.append("%s: %s was not given" % [kit.id, gun])
				continue
			var fitting := _game.player_for(SHOOTER).arsenal.fitting_at(at)
			var mounts: Dictionary = kit.attachments[gun]
			for mount: Variant in mounts:
				checked += 1
				if fitting.attachment_on(StringName(str(mount))) != StringName(str(mounts[mount])):
					refused.append("%s %s.%s=%s" % [kit.id, gun, mount, mounts[mount]])
	_check(refused.is_empty() and checked > 0, "%d fittings are on their guns" % checked, ", ".join(refused))
	_done()


func _each_weapon() -> void:
	_section("a bot holding each weapon uses it")
	var dealt := _dealt()
	var harmless: Array[String] = []
	var dry: Array[String] = []
	var unthrown: Array[String] = []
	var tried := 0
	for def in FcContent.weapons():
		if not dealt.has(def.id):
			continue
		tried += 1
		var kit: FcBotLoadouts.Kit = dealt[def.id][0]
		var slot_name: StringName = dealt[def.id][1]
		var item := def.id
		for named: StringName in kit.pools.get(slot_name, [kit.items[slot_name]]):
			if FcContent.Roles.stand_in(named) == def.id:
				item = named
		if FcContent.is_grenade_slot(def.slot):
			var why := await _throws(kit, slot_name, item)
			if why != "":
				unthrown.append("%s %s" % [def.id, why])
			continue
		var started := Time.get_ticks_msec()
		var seen := await _shoots(kit, slot_name, item, def)
		print("    .. %s %s %d ms" % [def.id, seen, Time.get_ticks_msec() - started])
		if not seen[0]:
			harmless.append("%s (%s)" % [def.id, seen[2]])
		if not seen[1]:
			dry.append(String(def.id))
	print("  %d weapons tried" % tried)
	_check(harmless.is_empty(), "every gun and blade hurts the target", ", ".join(harmless))
	_check(dry.is_empty(), "every magazine gun is reloaded and filled again", ", ".join(dry))
	_check(unthrown.is_empty(), "every throwable leaves the hand and goes off", ", ".join(unthrown))
	_done()


func _place(dist: float) -> void:
	var tick := _game.current_tick()
	var bot := _game.player_for(SHOOTER)
	var target := _game.player_for(TARGET)
	_game.projectiles.clear()
	bot.spawn(Transform3D(Basis(), Vector3(-10.0, 0.05, -20.0)), tick)
	target.spawn(Transform3D(Basis(), Vector3(-10.0, 0.05, -20.0 - dist)), tick)
	_game.combat.health_of(TARGET).health = 1.0e7
	_game.combat.health_of(SHOOTER).health = 1.0e7
	bot.arsenal.disabled = false
	FcBots.forget(_game, SHOOTER)


## The way a match drives its bots ([code]fc_client_bots.gd[/code]): the native batch when it takes them.
func _think(bot: FcPlayer, mind: FcBots.Mind) -> Array[Object]:
	if not GSBotThinkAll.available():
		return FcBots.think(_game, bot, mind, _game.current_tick(), float(TICK_RATE))
	var players: Array[FcPlayer] = [bot]
	var minds: Array[FcBots.Mind] = [mind]
	var made := FcBotThreads.think_all(_game, players, minds, _game.current_tick(), float(TICK_RATE))
	var commands: Array[Object] = []
	commands.assign(made[0])
	return commands


## [hurt the target, reloaded, what it saw].
func _shoots(kit: FcBotLoadouts.Kit, slot_name: StringName, item: StringName, def: GSWeaponDef) -> Array:
	var near := float(def.params.get(&"bot_min_range", 0.0))
	var far := float(def.params.get(&"max_range", 100.0))
	var dist := minf(maxf(12.0, near + 3.0), far * 0.6)
	if slot_name == &"melee":
		dist = 1.2
	_place(dist)
	var at := _give(kit, slot_name, item)
	if at == 0:
		return [false, true, "not given"]
	var bot := _game.player_for(SHOOTER)
	var _e := bot.arsenal.equip(at)
	var held := bot.arsenal.slot_at(at)
	var magazine_gun := held.def.uses_magazine()
	# One round left, so the reload comes at once.
	if magazine_gun:
		held.magazine = 1
	var mind := FcBots.Mind.new()
	mind.seed = 11
	var health := _game.combat.health_of(TARGET)
	var whole := health.health
	var emptied := false
	var reloaded := not magazine_gun
	var hurt := false
	for i in int(GUN_SECONDS * TICK_RATE):
		var commands := _think(bot, mind)
		_game.tick({SHOOTER: commands})
		if magazine_gun:
			emptied = emptied or held.magazine == 0
			reloaded = reloaded or (emptied and held.magazine > 0)
		hurt = hurt or health.health < whole
		if hurt and reloaded:
			break
		if i % TICK_RATE == 0:
			await get_tree().process_frame
	var seen := "%.0f m, holds %s, mag %d" % [dist, bot.arsenal.current().id(), held.magazine]
	return [hurt, reloaded, seen]


## A brain that wants to throw while [member wants] holds, and nothing else.
class ThrowBrain extends GSBotBrain:
	var wants := true

	func think(_me: GSBotContact, _world: GSBotWorld, _now: float) -> GSBotIntent:
		var out := GSBotIntent.new()
		out.throw = wants
		return out

	# A script's own seat hook: gs-sim then asks [method think] instead of thinking natively.
	func row_intent() -> GSBotIntent:
		return super()


## "" when the throwable left the hand and, unless it is a mine that waits, went off.
func _throws(kit: FcBotLoadouts.Kit, slot_name: StringName, item: StringName) -> String:
	_place(10.0)
	var at := _give(kit, slot_name, item)
	if at == 0:
		return "was not given"
	var bot := _game.player_for(SHOOTER)
	var mine := int(bot.arsenal.slot_at(at).def.params.get(&"fuse_ticks", 0)) > 60 * TICK_RATE
	var mind := FcBots.Mind.new()
	mind.seed = 11
	# The first think makes the bot's brain; one that only ever asks for a throw then takes its place.
	var _first := _think(bot, mind)
	var brain := ThrowBrain.new(mind.seed, mind.brain.settings)
	mind.brain = brain
	var launched := _launched
	var detonated := _detonated
	for i in int(THROW_SECONDS * TICK_RATE):
		var commands := _think(bot, mind)
		if mind.throw_stage == FcBots.THROW_BACK:
			brain.wants = false
		_game.tick({SHOOTER: commands})
		if i % TICK_RATE == 0:
			await get_tree().process_frame
	if _launched == launched:
		return "never left the hand"
	if _detonated == detonated and not mine:
		return "never went off"
	return ""


## One match of every role, counting what each bot's gun spent.
func _match() -> void:
	_section("a bot match spreads its fire over the pools")
	FcBotLoadouts.mode = FcBotLoadouts.ALL
	var game := _boot()
	_check(game.setup(FcMap.by_id(&"dm_atrium")).ok, "the game sets up on dm_atrium")
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.match_node.rules.respawn_delay_sec = 1.0
	var minds := {}
	for i in MATCH_BOTS:
		var id := FcGame.BOT_SESSION_BASE + 1 + i
		var _a := game.add_player(id, "Bot%d" % i)
		minds[id] = FcBots.Mind.new()
		minds[id].seed = 7 + i
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	var spent := {}
	var mags := {}
	var drawn := {}
	for i in int(MATCH_SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for id: int in minds:
			commands[id] = FcBots.think(game, game.player_for(id), minds[id], tick, float(TICK_RATE))
		game.tick(commands)
		for id: int in minds:
			var bot := game.player_for(id)
			if bot == null or not bot.is_alive():
				continue
			var held := bot.arsenal.slot_at(bot.arsenal.current_slot())
			if held == null or held.def == null:
				continue
			drawn[held.id()] = true
			var key := "%d/%s" % [id, held.id()]
			if mags.has(key) and held.magazine < int(mags[key]):
				spent[held.id()] = int(spent.get(held.id(), 0)) + int(mags[key]) - held.magazine
			mags[key] = held.magazine
		if i % TICK_RATE == 0:
			await get_tree().process_frame
	var lines := PackedStringArray()
	for id: StringName in spent:
		lines.append("%s %d" % [id, spent[id]])
	lines.sort()
	print("  %d weapons held, %d fired (rounds): %s" % [drawn.size(), spent.size(), ", ".join(lines)])
	_check(spent.size() >= 20, "at least 20 different weapons are fired", "%d" % spent.size())
	remove_child(game)
	game.queue_free()
	_done()


func _boot() -> FcGame:
	var game := FcGame.new()
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	return game


func _free() -> void:
	remove_child(_game)
	_game.queue_free()


func _section(title: String) -> void:
	_entered += 1
	print("")
	print("-- %s" % title)


func _done() -> void:
	_completed += 1

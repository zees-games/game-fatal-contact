extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerRow := preload("../game/fc_player_row.gd")
const FcRosterGuns := preload("../game/fc_roster_guns.gd")
const FcSpreadPass := preload("../game/fc_spread_pass.gd")
const NativeLaneSwitch := preload("native_lane_switch.gd")

## `sv_native_weapon_clock`: a held trigger counted by gs-sim plays the same bot match as the script's count, bit for bit
## every tick (body, magazine, reserve, timers) and in the held count at the end, and so does a match that turns the cvar
## over every second. The passes that end a gun's whole turn before the count is asked are off for these, and one more match
## with them on (the default) must be the script's too and end its guns in gs-sim. The clock's matches leave the bots' recoil
## compensation off: [method FcBots.recoil_row] reads the state of a firing bot's weapon each tick, and a read takes the loan
## back, so no count would last. The default match keeps it on, against a script match that has it on too. Without gs-sim's API 5 or gs-weapon level 86 only the script lane runs.

const TABLE_API := 5
## The held count in a row of `GSSimWorld.clocks`.
const WORLD_HELD := 12
const TICK_RATE := 66
const BOTS := 15
const SECONDS := 6.0
const SECTIONS := 1
const CHECKS := 7

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: a held trigger counted by gs-sim plays the script's match to the bit")
	var api: int = ClassDB.class_get_integer_constant(FcPlayerRow.CLASS, &"API") if ClassDB.class_exists(FcPlayerRow.CLASS) else 0
	var native := FcPlayerRow.available() and api >= TABLE_API and GSAddonApi.build_level("gs_weapon") >= FcPlayerRow.GSW_CLOCK_LEVEL
	if not native:
		print("no GSSimPlayerState API %d or gs_weapon below level %d: only the script lane is exercised" % [TABLE_API, FcPlayerRow.GSW_CLOCK_LEVEL])
	_entered += 1
	var was := GSWeaponArsenal.clock_loans
	var passes := NativeLaneSwitch.new()
	# The spread pass runs the lane itself ([method FcPlayerRow.cooling_tick]).
	passes.off([FcSpreadPass])
	var compensated := FcBots.recoil_compensation
	var aimed := await _play(false, false)
	FcBots.recoil_compensation = false
	var script := await _play(false, false)
	var lane := script
	var turned := script
	if native:
		lane = await _play(true, false)
		turned = await _play(true, true)
	FcBots.recoil_compensation = compensated
	passes.restore()
	GSWeaponArsenal.clock_loans = was
	var ended0 := FcRosterGuns.ended
	var shipped := await _play(was, false)
	var ended := FcRosterGuns.ended - ended0
	_check(script[0].size() == int(SECONDS * TICK_RATE) + 1, "the match was played (%d digests)" % script[0].size())
	_check(script[1] > 0, "shots were fired in it (%d rounds)" % script[1])
	_check(lane[0] == script[0], "every tick's states and weapons are the script's to the bit", "first differing tick %d" % _first_diff(script[0], lane[0]))
	_check(turned[0] == script[0], "and with the cvar turned over every second", "first differing tick %d" % _first_diff(script[0], turned[0]))
	_check(script[2] == 0, "with the cvar off no cooling tick skipped the arsenal (%d)" % script[2])
	_check(not native or (lane[2] > 0 and turned[2] > 0 and turned[2] < lane[2]),
		"with it on cooling ticks skipped it (%d, %d turned over)" % [lane[2], turned[2]])
	_check(shipped[0] == aimed[0] and (not native or ended > 0), "as shipped, with every pass on, it is the script's match and gs-sim ended the guns (%d)" % ended,
		"first differing tick %d" % _first_diff(aimed[0], shipped[0]))
	_completed += 1
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _first_diff(a: PackedStringArray, b: PackedStringArray) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())


## The held count where it is kept: gs-sim's world holds it for a gun whose turns it takes and by design does not list a
## change of it for the script (`GSSimWorld.changed`), so the arsenal's own copy is an old one there.
func _held_ticks(game: FcGame, player: FcPlayer) -> int:
	if player.rust_turn:
		var clocks: PackedFloat64Array = game._rust_tick._world.call(&"clocks", player.player_id)
		return int(clocks[WORLD_HELD])
	return player.arsenal._held_ticks


## One match: [per-tick digests and one of the held counts, rounds that left a magazine, cooling ticks with no arsenal call]. [param turn]:
## the cvar turns over every second.
func _play(native: bool, turn: bool) -> Array:
	GSWeaponArsenal.clock_loans = native
	var game := FcGame.new()
	game.name = "Arena_clock_%d%d" % [1 if native else 0, 1 if turn else 0]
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
	var players: Array = []
	var minds: Array = []
	for i in BOTS:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			minds.append(mind)
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	var skips0 := FcPlayerRow.clock_skips
	var digests := PackedStringArray()
	var fired := 0
	var held := PackedInt64Array()
	held.resize(players.size())
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			commands[players[i].player_id] = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
		if turn and tick_index % TICK_RATE == 0:
			GSWeaponArsenal.clock_loans = (tick_index / TICK_RATE) % 2 == 0
		game.tick(commands)
		var row := PackedFloat64Array()
		for i in players.size():
			var p: FcPlayer = players[i]
			var w: GSWeaponSlot = p.arsenal.current()
			var mag: int = w.magazine if w != null else 0
			if mag < held[i]:
				fired += held[i] - mag
			held[i] = mag
			row.append_array([mag, p.arsenal.ammo().count(w.def.ammo_type) if w != null else 0, p.arsenal._next_use_tick, p.arsenal._reload_done_tick, p.arsenal._buffer_until])
			var s: GSFpsState = p.controller.state if p.controller != null else null
			if s == null:
				continue
			row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch,
				s.tick, s.mode, p.health.health, p.health.armour, p.health.last_damage_tick, 1.0 if p.health.alive else 0.0])
		digests.append(row.to_byte_array().hex_encode().md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	# Only now: reading a held count takes its loan back.
	var counts := PackedInt64Array()
	for p: FcPlayer in players:
		var _c := counts.append(_held_ticks(game, p))
	digests.append(str(counts))
	var out := [digests, fired, FcPlayerRow.clock_skips - skips0]
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out


extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcSettledPass := preload("../game/fc_settled_pass.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerRow := preload("../game/fc_player_row.gd")
const FcRustTick := preload("../game/fc_rust_tick.gd")
const FcSpreadPass := preload("../game/fc_spread_pass.gd")
const FcWalkAims := preload("../game/fc_walk_aims.gd")
const FcWalkRows := preload("../game/fc_walk_rows.gd")
const FcWalkTold := preload("../game/fc_walk_told.gd")
const FcWalkSpans := preload("../game/fc_walk_spans.gd")

## `sv_native_settled` turns from gs-sim's one answer match the script turn bit for bit every tick (also turned over
## midway), as do `sv_native_turns`, `sv_native_walk` (runs of settled neighbours) and `sv_native_walk_quiet`.
## Without the library's API 6 only the script lane runs.

const TICK_RATE := 66
const BOTS := 15
const SECONDS := 6.0
## Fast enough that hurt bots regenerate between hits, and no whole number a tick.
const REGEN := 7.3
const DELAY_SEC := 0.4

const SECTIONS := 1
const CHECKS := 26

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: settled turns from gs-sim's answer play the script's match to the bit")
	var native := FcSettledPass.available()
	if not native:
		print("no GSSimPlayerState API %d: only the script lane is exercised" % FcSettledPass.STATE_API)
	_entered += 1
	var was := _cvars()
	# These lanes run only where the Rust tick does not take the weapon turns first: with it on every match here, the
	# script's too, is the Rust tick's (headless_rust_tick_parity compares that one).
	var was_rust := FcRustTick.enabled
	FcRustTick.enabled = false
	FcSpreadPass.enabled = true
	FcPlayer.walk_lean = false
	var long := await _play(native, false, native)
	FcPlayer.walk_lean = true
	var script := await _play(false, false)
	# sv_native_weapon_spread 0: every resting weapon's spread joins the script's idle batch.
	FcSpreadPass.enabled = false
	var unlent := await _play(false, false)
	FcSpreadPass.enabled = true
	var lane := script
	var turned := script
	if native:
		lane = await _play(true, false)
		turned = await _play(true, true)
	# The body's half of busy turns, with the settled ones, turned over, and alone.
	var turns_native := native and FcSettledPass._turns_ok
	var busy := script
	var busy_turned := script
	var alone := script
	if turns_native:
		busy = await _play(true, false, true)
		busy_turned = await _play(true, true, true)
		alone = await _play(false, false, true)
	# Runs of settled neighbours in one call, over everything above.
	var spans := turns_native and FcWalkSpans.available()
	if not spans:
		print("no GSSimServerTick API %d or gs_player_controller level %d: no spans are exercised" % [FcWalkSpans.TICK_API, FcWalkSpans.BATCH_LEVEL])
	var walked := await _play(true, false, true, 1) if spans else script
	var walked_turned := await _play(true, false, true, 2) if spans else script
	# And the quiet turns among them, also without the settled ones.
	var quiet_spans := spans and FcWalkSpans._quiet_ok
	var through := await _play(true, false, true, 1, true) if quiet_spans else script
	var through_turned := await _play(true, true, true, 2, true) if quiet_spans else script
	# And every turn asked from gs-sim's own rows, turned over against the script's passes.
	var rows := quiet_spans and FcWalkRows.available()
	if not rows:
		print("no GSSimPlayerState API %d, GSSimServerTick API %d or gs_weapon level %d: no rows are asked" % [FcWalkRows.STATE_API, FcWalkRows.TICK_API, FcWalkRows.GSW_LEVEL])
	var asked := await _play(true, false, true, 1, true, 1) if rows else script
	var asked_turned := await _play(true, false, true, 1, true, 2) if rows else script
	_restore(was)
	FcRustTick.enabled = was_rust
	_check(script[0].size() == int(SECONDS * TICK_RATE), "the match was played (%d ticks)" % script[0].size())
	_check(script[1] > 0, "health regenerated in it (%d player ticks)" % script[1])
	_check(long[0] == script[0], "fc_walk_lean 0 plays the same match to the bit", "first differing tick %d" % _first_diff(script[0], long[0]))
	_check(lane[0] == script[0], "every tick's states, spread and vitals are the script's to the bit", "first differing tick %d" % _first_diff(script[0], lane[0]))
	_check(turned[0] == script[0], "and with the cvar turned over every second", "first differing tick %d" % _first_diff(script[0], turned[0]))
	_check(script[2] == 0, "with the cvar off no turn was settled (%d)" % script[2])
	_check(not native or (lane[2] > 0 and turned[2] > 0 and turned[2] < lane[2]),
		"with it on settled turns were taken (%d, %d turned over)" % [lane[2], turned[2]])
	_check(busy[0] == script[0] and alone[0] == script[0], "quiet turns are the script's to the bit, with the settled ones and alone",
		"first differing ticks %d and %d" % [_first_diff(script[0], busy[0]), _first_diff(script[0], alone[0])])
	_check(busy_turned[0] == script[0], "and with both cvars turned over every second", "first differing tick %d" % _first_diff(script[0], busy_turned[0]))
	_check(script[3] == 0 and (not turns_native or (busy[3] > 0 and alone[3] > busy[3])),
		"quiet turns were taken only with the cvar on (%d, %d alone)" % [busy[3], alone[3]])
	_check(walked[0] == script[0], "settled turns taken in runs are the script's to the bit", "first differing tick %d" % _first_diff(script[0], walked[0]))
	_check(walked_turned[0] == script[0], "and with sv_native_walk turned over every second", "first differing tick %d" % _first_diff(script[0], walked_turned[0]))
	_check(busy[4] == 0 and (not spans or (walked[4] > 0 and walked_turned[4] > 0 and walked_turned[4] < walked[4])),
		"runs were taken only with the cvar on (%d, %d turned over)" % [walked[4], walked_turned[4]])
	_check(through[0] == script[0], "quiet turns taken in the runs are the script's to the bit", "first differing tick %d" % _first_diff(script[0], through[0]))
	_check(through_turned[0] == script[0], "and with every cvar turned over every second", "first differing tick %d" % _first_diff(script[0], through_turned[0]))
	_check(walked[5] == 0 and (not quiet_spans or (through[5] > 0 and through_turned[5] > 0)),
		"quiet turns were taken in runs only with the cvar on (%d, %d turned over)" % [through[5], through_turned[5]])
	_check_rows(rows, script, through, asked, asked_turned)
	_check(unlent[0] == script[0], "sv_native_weapon_spread 0 and 1 play the same match to the bit", "first differing tick %d" % _first_diff(script[0], unlent[0]))
	_check(script[11] > 0 and unlent[11] == 0, "resting spreads were ticked in gs-sim only with sv_native_weapon_spread on (%d, %d off)" % [script[11], unlent[11]])
	_check(rows and FcSpreadPass._due_ok and FcWalkRows._leaves_ok and FcWalkRows._quiet_leaves_ok and FcWalkTold.available(),
		"the library has every lane this suite compares")
	_completed += 1
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## What asking the turns from gs-sim's own rows changed, and what it did not.
func _check_rows(rows: bool, script: Array, through: Array, asked: Array, asked_turned: Array) -> void:
	_check(asked[0] == script[0], "turns asked from gs-sim's own rows are the script's to the bit", "first differing tick %d" % _first_diff(script[0], asked[0]))
	_check(asked_turned[0] == script[0], "and with sv_native_walk_rows turned over every second", "first differing tick %d" % _first_diff(script[0], asked_turned[0]))
	_check(not rows or (through[6] == 0 and asked[6] > 0 and asked_turned[6] > 0 and asked_turned[6] < asked[6] and asked[4] >= through[4]),
		"the rows answered ticks only with the cvar on, with no fewer turns in runs (%d, %d turned over; %d turns to %d)" % [asked[6], asked_turned[6], asked[4], through[4]])
	_check(through[7] == 0 and (not rows or not FcSpreadPass._due_ok or (asked[7] > 0 and asked_turned[7] < asked[7])),
		"gs-sim queued spreads itself only in the walks it asked (%d, %d turned over)" % [asked[7], asked_turned[7]])
	_check(through[8] == 0 and (not rows or not FcWalkRows._leaves_ok or (asked[8] > 0 and asked_turned[8] < asked[8])),
		"settled turns wrote back only their changes where gs-sim named them (%d, %d turned over)" % [asked[8], asked_turned[8]])
	_check(through[9] == 0 and (not rows or not FcWalkRows._quiet_leaves_ok or (asked[9] > 0 and asked_turned[9] < asked[9])),
		"so did quiet turns (%d, %d turned over)" % [asked[9], asked_turned[9]])
	_check(through[10] == 0 and (not rows or not FcWalkTold.available() or (asked[10] > 0 and asked_turned[10] < asked[10])),
		"the rows were asked from told commands only with the cvars on (%d, %d turned over)" % [asked[10], asked_turned[10]])


func _first_diff(a: PackedStringArray, b: PackedStringArray) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())


## The cvars the matches turn, in [method _restore]'s order.
func _cvars() -> Array[bool]:
	return [FcSettledPass.enabled, FcSettledPass.turns_enabled, FcPlayer.walk_lean, FcWalkSpans.enabled, FcWalkSpans.quiet_enabled,
		FcWalkRows.enabled, FcPlayerRow.guard_on_write, FcPlayer.eyes_on_shot, FcSpreadPass.due_enabled, FcWalkRows.commands, FcWalkAims.enabled,
		FcWalkRows.leaves, FcWalkRows.quiet_leaves, FcWalkTold.enabled, FcSpreadPass.enabled]


func _restore(was: Array[bool]) -> void:
	FcSettledPass.enabled = was[0]
	FcSettledPass.turns_enabled = was[1]
	FcPlayer.walk_lean = was[2]
	FcWalkSpans.enabled = was[3]
	FcWalkSpans.quiet_enabled = was[4]
	FcWalkRows.enabled = was[5]
	FcPlayerRow.guard_on_write = was[6]
	FcPlayer.eyes_on_shot = was[7]
	FcSpreadPass.due_enabled = was[8]
	FcWalkRows.commands = was[9]
	FcWalkAims.enabled = was[10]
	FcWalkRows.leaves = was[11]
	FcWalkRows.quiet_leaves = was[12]
	FcWalkTold.enabled = was[13]
	FcSpreadPass.enabled = was[14]


## Turns the cvars [method _play] was asked to over, at the start of [param second].
func _turn_over(second: int, turn: bool, quiet: bool, walk: int, asks: int) -> void:
	if turn:
		FcSettledPass.enabled = second % 2 == 0
		FcSettledPass.turns_enabled = quiet and FcSettledPass.enabled
	if walk == 2:
		FcWalkSpans.enabled = second % 2 == 0
	if asks == 2:
		FcWalkRows.enabled = second % 2 == 0
		FcPlayerRow.guard_on_write = second % 4 < 2
		FcPlayer.eyes_on_shot = second % 8 < 4
		FcSpreadPass.due_enabled = second % 8 < 4
		FcWalkRows.commands = second % 3 != 1
		FcWalkAims.enabled = second % 3 != 2
		FcWalkRows.leaves = second % 4 != 3
		FcWalkRows.quiet_leaves = second % 5 != 2
		FcWalkTold.enabled = second % 5 != 3


func _set_lanes(native: bool, quiet: bool, walk: int, walk_quiet: bool, asks: int) -> void:
	FcWalkRows.enabled = asks > 0
	FcPlayerRow.guard_on_write = true
	FcPlayer.eyes_on_shot = true
	FcSpreadPass.due_enabled = true
	FcWalkRows.commands = true
	FcWalkAims.enabled = true
	FcWalkRows.leaves = true
	FcWalkRows.quiet_leaves = true
	FcWalkTold.enabled = true
	FcWalkSpans.quiet_enabled = walk_quiet
	FcWalkSpans.enabled = walk > 0
	FcSettledPass.enabled = native
	FcSettledPass.turns_enabled = quiet


## The counters [method _play] answers the rise of, in its order.
func _counts() -> Array[int]:
	return [FcSettledPass.turns, FcSettledPass.quiets, FcWalkSpans.taken, FcWalkSpans.quiet_taken, FcWalkRows.passes,
		FcSpreadPass.due_ticks, FcWalkRows.left_lean, FcWalkRows.quiet_lean, FcWalkTold.passes, FcSpreadPass.ticks]


## The bots of [param game], a mind each into [param minds].
func _join(game: FcGame, minds: Array) -> Array:
	# The server's own setting and the class's delay: every spawn writes the class's numbers over what a suite puts on a player.
	game.config.player_regen = REGEN
	game.player_stack.classes.catalogue.classes[0].regen_delay_sec = DELAY_SEC
	var players: Array = []
	for i in BOTS:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			minds.append(mind)
	return players


## What a suite built on this one also reads of each tick, into [param row], before anything asks the players.
func _watch(_game: FcGame, _players: Array, _tick_index: int, _row: PackedFloat64Array) -> void:
	pass


## One match: [per-tick digests, living players healed, settled turns, quiet turns, players in runs, quiet in runs,
## ticks from rows, spread ticks queued]. [param turn]: cvars turn over every second. [param quiet]: sv_native_turns.
## [param walk], [param walk_quiet], [param asks] (sv_native_walk, _quiet, _rows): off, on, or turned over (2).
func _play(native: bool, turn: bool, quiet: bool = false, walk: int = 0, walk_quiet: bool = false, asks: int = 0) -> Array:
	_set_lanes(native, quiet, walk, walk_quiet, asks)
	var game := FcGame.new()
	game.name = "Arena_settled_%d%d%d%d%d" % [int(native) + 2 * int(quiet), int(turn), walk, int(walk_quiet), asks]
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
	var minds: Array = []
	var players := _join(game, minds)
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	var was := _counts()
	var digests := PackedStringArray()
	var rose := 0
	var held := PackedFloat64Array()
	held.resize(players.size())
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			commands[players[i].player_id] = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
		if tick_index % TICK_RATE == 0:
			_turn_over(tick_index / TICK_RATE, turn, quiet, walk, asks)
		# The rules change mid-match: a ceiling under the maximum for the last third.
		if tick_index == int(SECONDS * TICK_RATE * 0.66):
			for p: FcPlayer in players:
				p.health.regen_ceiling = 80.0
		# As the net bridge tells them.
		FcWalkTold.begin(game._native_tick.state)
		for id: int in commands:
			FcWalkTold.net(id, commands[id][1])
		FcWalkTold.seal()
		game.tick(commands)
		FcWalkTold.close()
		var row := PackedFloat64Array()
		_watch(game, players, tick_index, row)
		for i in players.size():
			var p: FcPlayer = players[i]
			if p.health.alive and p.health.health > held[i] and held[i] > 0.0:
				rose += 1
			# Asked, not read: with fc_walk_eyes a settled turn leaves the last eye standing.
			var eye := p.muzzle_position()
			held[i] = p.health.health if p.health.alive else 0.0
			var s: GSFpsState = p.controller.state if p.controller != null else null
			if s == null:
				continue
			row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch,
				s.tick, s.mode, p.health.health, p.health.armour, p.health.last_damage_tick, 1.0 if p.health.alive else 0.0,
				p._fit_k, eye.x, eye.y, eye.z, 1.0 if p.aiming else 0.0, 1.0 if p._idle_now else 0.0, 1.0 if p._cool_now else 0.0])
			# What a lean write-back (sv_native_walk_leave) may skip.
			if p.health.alive:
				if p._view_owed:
					p.take_view()
				row.append_array([p.global_position.x, p.global_position.y, p.global_position.z, p._command.slot, p._command.buttons, p._command.yaw, p._command.pitch])
			# Now and then: the read takes the lent spread state back.
			if tick_index % 47 == 46:
				var _a := row.append(p.arsenal.spread_now())
		digests.append(row.to_byte_array().hex_encode().md5_text())
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	var out := [digests, rose]
	var now := _counts()
	for i in now.size():
		out.append(now[i] - was[i])
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out


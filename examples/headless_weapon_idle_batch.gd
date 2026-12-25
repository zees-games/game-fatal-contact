extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayerIdle := preload("../game/fc_player_idle.gd")
const FcRosterGuns := preload("../game/fc_roster_guns.gd")
const NativeLaneSwitch := preload("native_lane_switch.gd")

## `fc_weapon_idle_batch` (one GSSimWeaponIdleBatch call a tick) plays the same match as one call per weapon: hashes compare with
## it off and on, with the lean cvars at 0 and with `sv_native_lanes` 0 and 2 (no lane miss) and `sv_wide_lanes` 0.
## The passes that end a gun's whole turn before the batch is asked are off for these, and one more match with them on (the
## default) must be the same and end its guns in gs-sim. Without the library only the script lane runs, and the suite says so.

const TICK_RATE := 33
const BOTS := 16
const SECONDS := 15.0

const SECTIONS := 1
const CHECKS := 10

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the idle weapon batch plays the same match")
	FcBots.tiers.above = -1
	_entered += 1
	var native := GSSim.has(&"weapon_idle")
	if not native:
		print("gs-sim has no weapon_idle module: only the script lane is exercised")
	var passes := NativeLaneSwitch.new()
	passes.off()
	FcPlayerIdle.weapon_idle_batch = false
	var off := await _play()
	var again := await _play()
	FcPlayerIdle.weapon_idle_batch = true
	var on := await _play()
	# fc_weapon_idle_lean 0, written the way the cvar writes it: the joins go through the rig's idle helpers.
	var rig_script: Script = AwWeaponRig
	rig_script.set(&"idle_batch_lean", false)
	var unlean := await _play()
	var flag_seen: bool = AwWeaponRig.idle_batch_lean
	rig_script.set(&"idle_batch_lean", true)
	# fc_weapon_join_lean 0: each join charged to p_weapons and asked for its hands, as before the per-flush charge.
	FcPlayerIdle.weapon_join_lean = false
	var unjoined := await _play()
	FcPlayerIdle.weapon_join_lean = true
	FcPlayerIdle.set_native_lanes(0)
	var two_asks := await _play()
	var arsenal_script: Script = preload("res://addons/gs_weapon/runtime/gs_weapon_arsenal.gd")
	var counted := GSAddonApi.build_level("gs_weapon") >= 79
	if counted:
		arsenal_script.set(&"lane_misses", 0)
	FcPlayerIdle.set_native_lanes(2)
	var verified := await _play()
	var misses: int = arsenal_script.get(&"lane_misses") if counted else 0
	FcPlayerIdle.set_native_lanes(1)
	var wide := FcPlayerIdle.wide_lanes
	var _off := FcPlayerIdle.set_wide_lanes(false)
	var narrow := await _play()
	var _back := FcPlayerIdle.set_wide_lanes(wide)
	passes.restore()
	var ended0 := FcRosterGuns.ended
	var shipped := await _play()
	var ended := FcRosterGuns.ended - ended0
	_check(off[0].size() > 10, "the match was played (%d digests, %d kills)" % [off[0].size(), off[1]])
	_check(off[0] == again[0], "two runs with the batch off are identical (the match is deterministic)")
	_check(on[0] == off[0], "the batch on plays the match the batch off plays (%d kills, %d batched weapon ticks)" % [on[1], on[2]])
	if native:
		_check(on[2] > 100 and off[2] == 0, "the weapons really ran through the batch (%d weapon ticks), and never with it off" % on[2])
	else:
		_check(on[2] == 0, "(skipped: no weapon_idle module) nothing batched")
	_check(not flag_seen and AwWeaponRig.idle_batch_lean and unlean[0] == on[0] and unlean[2] == on[2],
		"the lean batch join plays the match the helper join plays (%d batched weapon ticks)" % unlean[2])
	_check(unjoined[0] == on[0] and unjoined[2] == on[2],
		"the per-flush join charge plays the match the per-join charge plays (%d batched weapon ticks)" % unjoined[2])
	_check(two_asks[0] == on[0] and two_asks[2] == on[2],
		"sv_native_lanes 0 (would_idle, then would_cool) plays the match the one lane ask plays (lanes ask %s, kernel %s)" % [FcPlayerIdle.lanes_ask, GSSim.has(&"weapon_lanes")])
	_check(verified[0] == on[0] and misses == 0,
		"sv_native_lanes 2 checks every lane answer against the script: the same match, %d misses" % misses)
	_check(narrow[0] == on[0] and (narrow[2] < on[2] if wide else narrow[2] == on[2]),
		"sv_wide_lanes 0 plays the same match (%d batched weapon ticks, %d with it %s)" % [narrow[2], on[2], "on" if wide else "off too: an addon or gs-sim is older"])
	_check(shipped[0] == off[0] and (not native or ended > 0), "as shipped, with every pass on, it is the same match and gs-sim ended the guns (%d)" % ended)
	_completed += 1
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## One match: [digests, kills, batched weapon ticks].
func _play() -> Array:
	var game := FcGame.new()
	game.name = "Arena_%d" % int(FcPlayerIdle.weapon_idle_batch)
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
	game.match_node.rules.respawn_delay_sec = 1.0
	var kills := [0]
	game.player_killed.connect(func(_entry: GSKillFeed.Entry) -> void: kills[0] += 1)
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
	var digests := PackedStringArray()
	var window := PackedStringArray()
	var batched := 0
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			var pair: Array = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
			var move: GSFpsCommand = pair[0]
			var fire: GSWeaponCommand = pair[1]
			commands[players[i].player_id] = pair
			window.append("%d:%.4f,%.4f,%d,%d" % [i, move.yaw, move.pitch, move.buttons, fire.buttons])
			var state: GSFpsState = players[i].controller.state if players[i].controller != null else null
			if state != null:
				window.append("%.4f,%.4f,%.4f" % [state.position.x, state.position.y, state.position.z])
			if players[i].health != null:
				window.append("%.3f" % players[i].health.health)
		game.tick(commands)
		batched += game._idle_owners.size()
		game._idle_owners.clear()
		if tick_index % 10 == 9:
			digests.append(" ".join(window).md5_text())
			window.clear()
		# One physics step every 8 ticks, never "a frame" (headless_botthreads says why).
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return [digests, kills[0], batched]


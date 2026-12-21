extends Node
## Server bot cost, one switch off against on: the same seeded 63-player match (62 bots and a person) played in turns by every lane, `think_all`
## timed per tick, each tick taken at its fastest over the rounds. The lanes must play the same match to the bit (digests compared), so
## the work is equal and the difference is the switch. Run it on one box through hv:
##   hv <worktree> scene res://tools/bench/bot_state_bench.tscn -- --switch=bots.near_when_read,arms.enabled --rounds=4 --seconds=6 [--fine]
## With no --switch it plays one lane; --fine prints the refresh, gate and finish sub-spans instead (their clocks cost, so compare totals without it).

const FcBots := preload("../../game/fc_bots.gd")
const FcBotContacts := preload("../../game/fc_bot_contacts.gd")
const FcBotArms := preload("../../game/fc_bot_arms.gd")
const FcBotThreads := preload("../../game/fc_bot_threads.gd")
const FcFrameProbe := preload("../../game/fc_frame_probe.gd")
const FcGame := preload("../../game/fc_game.gd")
const FcMap := preload("../../maps/fc_map.gd")
const FcPlayer := preload("../../game/fc_player.gd")
const FcImportedMaps := preload("../../maps/fc_imported_maps.gd")

const TICK_RATE := 66
const MAP := &"cp-orange-x3"
## Ticks before the clock counts: the join, the first spawns and the first plans.
const WARM := 66

var _bots := 62
var _seconds := 6.0
var _rounds := 4
var _switch := ""
var _fine := false


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=")
		match kv[0]:
			"switch": _switch = kv[1]
			"rounds": _rounds = int(kv[1])
			"seconds": _seconds = float(kv[1])
			"bots": _bots = int(kv[1])
			"fine": _fine = true
	_run.call_deferred()


func _run() -> void:
	var def: Variant = FcMap.by_id(MAP) if FcImportedMaps.has(MAP) else FcMap.dm_box()
	print("bot_state_bench: %d bots and a person on %s, %d s, switch %s, gs-sim %s, tiers %s, think_every %d" % [_bots,
		MAP if FcImportedMaps.has(MAP) else &"the box map", int(_seconds), _switch, ClassDB.class_exists(&"GSSimBotContacts"),
		FcBots.tiers.applies(_bots + 1), FcBots.think_every])
	var lanes: Array = [false, true] if _switch != "" else [true]
	var best: Array = []
	var first: Array = []
	for lane: bool in lanes:
		best.append(PackedInt64Array())
	if _fine:
		FcFrameProbe.fine = true
		FcFrameProbe.set_interval(1.0e9)
	for r in _rounds:
		for k in lanes.size():
			# The lanes swap order each round, so neither always runs on the warmer cache.
			var at := k if r % 2 == 0 else lanes.size() - 1 - k
			if _switch != "":
				_set_switch(lanes[at])
			var run := await _play(def)
			if first.is_empty():
				first = run
			var differs := 0
			for i in run[0].size():
				if run[0][i] != first[0][i]:
					differs += 1
			print("round %d %s: %.1f us/tick, %d of %d ticks differ from the first run" % [r, lanes[at], _mean(run[1]), differs, run[0].size()])
			best[at] = run[1] if best[at].is_empty() else _least(best[at], run[1])
	for k in lanes.size():
		var sorted: PackedInt64Array = best[k].duplicate()
		sorted.sort()
		print("BEST %s: mean %.1f us, p50 %d, p95 %d, max %d (think_all, %d ticks, fastest of %d rounds)" % [lanes[k], _mean(best[k]),
			sorted[sorted.size() / 2], sorted[int(sorted.size() * 0.95)], sorted[-1], sorted.size(), _rounds])
	if _fine:
		var ticks := float(_rounds * lanes.size() * (int(_seconds * TICK_RATE) + 0))
		var rows := FcFrameProbe.sections()
		for section: StringName in rows:
			if rows[section][0] / ticks >= 1.0:
				print("FINE %-14s %8.1f us/tick %7.1f calls/tick" % [section, rows[section][0] / ticks, rows[section][1] / ticks])
	get_tree().quit(0)


func _set_switch(on: bool) -> void:
	for name: String in _switch.split(","):
		var kv := name.split(".")
		var script: GDScript = {"bots": FcBots, "contacts": FcBotContacts, "arms": FcBotArms}[kv[0]]
		script.set(kv[1], on)
		if script.get(kv[1]) != on:
			push_error("no switch %s" % name)
			get_tree().quit(1)


static func _mean(a: PackedInt64Array) -> float:
	var sum := 0
	for v: int in a:
		sum += v
	return sum / maxf(a.size(), 1.0)


static func _least(a: PackedInt64Array, b: PackedInt64Array) -> PackedInt64Array:
	var out := PackedInt64Array()
	for i in mini(a.size(), b.size()):
		out.append(mini(a[i], b[i]))
	return out


## One match: [per-tick digests of commands and states, think_all usec per tick past the warm-up].
func _play(def: Variant) -> Array:
	var game := FcGame.new()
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
	for i in _bots:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			minds.append(mind)
	var _person := game.add_player(7, "Person")
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	var digests := PackedStringArray()
	var spent := PackedInt64Array()
	for i in int(_seconds * TICK_RATE):
		var tick := game.current_tick()
		var t0 := Time.get_ticks_usec()
		var all := FcBotThreads.think_all(game, players, minds, tick, float(TICK_RATE))
		var took := Time.get_ticks_usec() - t0
		if i >= WARM:
			spent.append(took)
		var commands := {}
		var row := PackedFloat64Array()
		for k in players.size():
			commands[players[k].player_id] = all[k]
			var s: GSFpsState = players[k].controller.state if players[k].controller != null else null
			if s != null:
				row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch, players[k].is_alive()])
		digests.append((row.to_byte_array().hex_encode() + var_to_str(all)).md5_text())
		game.tick(commands)
		if i % 8 == 0:
			await get_tree().physics_frame
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return [digests, spent]

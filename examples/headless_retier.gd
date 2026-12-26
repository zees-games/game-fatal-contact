extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcTickRetier := preload("../game/fc_tick_retier.gd")
const FcTickRescale := preload("../game/fc_tick_rescale.gd")
const FcNetBridge := preload("../game/fc_net_bridge.gd")
const FcKillViewServer := preload("../game/fc_killview_server.gd")
const FcMenuChoice := preload("../game/fc_menu_choice.gd")

## A solo server picks its tick rate by player count, and keeps picking it: 3 bots then 64 bots mid-session moves 66 Hz to 33 Hz,
## ticks that outrun their length step one tier down, and the knobs (0 = off) hold it still. The rate reaches the engine, every player, the lag-comp ring, and a live match carries on through it: no rebuild, no restart.

const SPEC := "players<=32:66,<=64:33,else:22"
const SECTIONS := 8
const CHECKS := 117

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the tick rate follows the player count while the server runs")
	var saved := [FcTickRetier.enabled, FcTickRetier.min_sec, FcTickRetier.over_sec, Engine.physics_ticks_per_second, FcTickRetier.ladder, FcTickRetier.headroom, FcTickRetier.up_sec, FcTickRetier.retry_sec]
	FcTickRetier.ladder = ""  # the first three sections are the table-only behaviour
	_decide()
	await _apply_mid_session()
	await _live_match_survives()
	await _rewind_history_survives()
	await _client_shots_survive()
	await _kill_views_survive()
	_knobs()
	_ladder()
	FcTickRetier.enabled = saved[0]
	FcTickRetier.min_sec = saved[1]
	FcTickRetier.over_sec = saved[2]
	Engine.physics_ticks_per_second = saved[3]
	FcTickRetier.ladder = saved[4]
	FcTickRetier.headroom = saved[5]
	FcTickRetier.quantile = 0.5
	FcTickRetier.up_sec = saved[6]
	FcTickRetier.retry_sec = saved[7]
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _decide() -> void:
	_entered += 1
	FcTickRetier.enabled = true
	FcTickRetier.min_sec = 0.0
	FcTickRetier.over_sec = 10.0
	var r := FcTickRetier.new()
	_check(r.step(SPEC, 4, 66, 66, false, 1.0) == 0, "4 players at 66 Hz stay")
	_check(r.step(SPEC, 65, 66, 66, false, 1.0) == 22, "65 players at 66 Hz move to 22 Hz")
	_check(r.step(SPEC, 33, 22, 66, false, 1.0) == 33, "33 players at 22 Hz move up to 33 Hz")
	_check(r.step(SPEC, 3, 33, 66, false, 1.0) == 66, "back to 3 players returns to 66 Hz")
	_check(FcTickRetier.lower_rate(SPEC, 66) == 33 and FcTickRetier.lower_rate(SPEC, 22) == 22, "the next lower tier is 33 from 66 and none below 22")
	# Sustained overload: one tier down, held until the count changes.
	var o := FcTickRetier.new()
	var got := 0
	for i in 12:
		got = o.step(SPEC, 20, 66, 66, true, 1.0)
		if got != 0:
			break
	_check(got == 33, "ticks over their length for 10 s step 66 Hz down to 33 Hz", str(got))
	_check(o.step(SPEC, 20, 33, 66, false, 1.0) == 0, "the stepped-down rate is not undone while the count is the same")
	_check(o.step(SPEC, 3, 33, 66, false, 1.0) == 66, "a changed count lifts the ceiling")
	var held := FcTickRetier.new()
	held.cap = 33
	_check(held.step(SPEC, 3, 33, 66, false, 1.0) == 0, "a rate chosen on the start menu is not climbed past")
	_check(held.step(SPEC, 65, 33, 66, false, 1.0) == 22, "a chosen rate still steps down for more players")
	_check(FcMenuChoice.rate_from({"sv_tickrate": "44"}) == 44 and FcMenuChoice.rate_from({}) == 0, "the start menu's tick rate is read, and none leaves the tiers")
	_check(FcMenuChoice.rate_from({"sv_tickrate": "5000"}) == 0, "a rate the game cannot run is refused")
	_completed += 1


func _apply_mid_session() -> void:
	_entered += 1
	var game := FcGame.new()
	game.name = "Arena_retier"
	game.tick_rate = 66
	Engine.physics_ticks_per_second = 66
	game.headless = true
	game.is_authority = true
	game.register_service = false
	game.time_limit_sec = 0.0
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	game.start(0)
	for i in 3:
		var _made := game.add_player(100 + i, "Bot%d" % i)
	game.tick({})
	var r := FcTickRetier.new()
	FcTickRetier.min_sec = 0.0
	_check(r.step(SPEC, game.player_ids().size(), game.tick_rate, 66, false, 1.0) == 0, "3 bots stay at 66 Hz")
	var ring66 := game.unlag_history()
	for i in 61:
		var _made := game.add_player(200 + i, "Bot%d" % (i + 3))
	_check(game.player_ids().size() == 64, "64 players in the game")
	var want := r.step(SPEC, game.player_ids().size(), game.tick_rate, 66, false, 1.0)
	_check(want == 33, "64 players ask for 33 Hz")
	_check(r.apply(game, null, want), "the re-tier applies")
	_check(game.tick_rate == 33 and Engine.physics_ticks_per_second == 33, "the game and the engine run 33 Hz")
	var all_new := true
	for id in game.player_ids():
		if game.player_for(id).controller.tick_rate != 33:
			all_new = false
	_check(all_new, "every player took the new rate")
	_check(game.unlag_history() < ring66, "the rewind ring is sized for the new rate (%d -> %d slots)" % [ring66, game.unlag_history()])
	_check(game.player_ids().size() == 64, "all 64 players are still in")
	game.tick({})
	game.tick({})
	_check(game.current_tick() > 0, "the game ticks on after the re-tier")
	_check(not r.apply(game, null, 33), "re-applying the same rate does nothing")
	_check(not r.apply(game, null, 10), "a rate outside 20-128 is refused")
	game.queue_free()
	await get_tree().process_frame
	_completed += 1


func _live_match_survives() -> void:
	_entered += 1
	var game := FcGame.new()
	game.name = "Arena_retier_live"
	game.tick_rate = 66
	Engine.physics_ticks_per_second = 66
	game.headless = true
	game.is_authority = true
	game.register_service = false
	game.time_limit_sec = 600.0
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	game.start(0)
	for i in 4:
		var _made := game.add_player(100 + i, "Bot%d" % i)
	var m := game.match_node
	for i in 66 * 40:
		if m.is_live():
			break
		game.tick({})
	for i in 66 * 5:
		game.tick({})
	_check(m.is_live() and m.seconds_in_state(game.current_tick()) >= 5.0, "a match is live and 5 s old")
	var score := m.scoreboard.record_for("100")
	score.score = 7
	score.kills = 3
	m.scoreboard.add_team_score(1, 4)
	m.rounds_won[1] = 2
	var p: Object = game.player_for(101)
	p.health.health = 41.0
	var r := FcTickRetier.new()
	for rate: int in [33, 22, 44, 66]:
		var now := game.current_tick()
		var round_was := m.round_number
		var left := m.seconds_remaining(now)
		var clock := game.sim_sec()
		var old := game.tick_rate
		p.health.invulnerable_until_tick = now + old * 3
		_check(r.apply(game, null, rate), "re-tier %d -> %d Hz applies" % [old, rate])
		_check(m.is_live() and m.round_number == round_was and game.current_tick() == now, "%d Hz: the same round carries on" % rate)
		_check(score.score == 7 and score.kills == 3 and m.scoreboard.team_score(1) == 4 and m.rounds_won[1] == 2, "%d Hz: the scores stay" % rate)
		_check(game.player_for(101) == p and is_equal_approx(p.health.health, 41.0), "%d Hz: the player and their health stay" % rate)
		var tol := 1.0 / float(rate) + 0.001
		_check(absf(m.seconds_remaining(now) - left) <= tol, "%d Hz: the round timer shows the same time left" % rate, "%.3f -> %.3f" % [left, m.seconds_remaining(now)])
		_check(absf(game.sim_sec() - clock) <= 0.001, "%d Hz: the seconds clock reads on" % rate)
		var guard := float(p.health.invulnerable_until_tick - now) / float(rate)
		_check(absf(guard - 3.0) <= tol, "%d Hz: 3 s of protection are still 3 s" % rate, "%.3f" % guard)
		for i in rate * 2:
			game.tick({})
		var gone := left - m.seconds_remaining(game.current_tick())
		_check(absf(gone - 2.0) <= 2.0 * tol, "%d Hz: 2 s of ticks take 2 s off the round" % rate, "%.3f" % gone)
	game.queue_free()
	await get_tree().process_frame
	_completed += 1


func _small_game(named: String) -> FcGame:
	var game := FcGame.new()
	game.name = named
	game.tick_rate = 66
	Engine.physics_ticks_per_second = 66
	game.headless = true
	game.is_authority = true
	game.register_service = false
	game.time_limit_sec = 0.0
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	game.start(0)
	for i in 2:
		var _made := game.add_player(100 + i, "Bot%d" % i)
	return game


## A shot fired just after a re-tier names a view tick from before it. The history was emptied at every re-tier, so its targets were
## traced where they stood now (250 target rewinds at one 44 -> 33 Hz change in a real match). Script rings, then GameSpice Sim's.
func _rewind_history_survives() -> void:
	_entered += 1
	for native: int in [0, 1]:
		var game := _small_game("Arena_retier_rewind%d" % native)
		game.native_unlag = native
		game.apply_native_unlag()
		var target: Node3D = game.player_for(101)
		for i in 40:
			target.global_position += Vector3(0.1, 0.0, 0.0)
			game.tick({})
		var r := FcTickRetier.new()
		for rate: int in [44, 33, 66]:
			var old := game.tick_rate
			var view := float(game.current_tick()) - 5.5
			var was: Variant = game.unlag_position_at(101, view)
			var applied := r.apply(game, null, rate)
			var kept: Variant = game.unlag_position_at(101, view)
			var label := "%s rings, %d -> %d Hz" % ["native" if native == 1 else "script", old, rate]
			_check(applied and was != null and kept != null and (kept as Vector3).is_equal_approx(was), "%s: a view tick from before the change still finds the target" % label, "%s -> %s" % [was, kept])
			for i in 3:
				game.tick({})
			var later: Variant = game.unlag_position_at(101, view)
			var fresh: Variant = game.unlag_position_at(101, float(game.current_tick()) - 1.0)
			_check(later != null and (later as Vector3).is_equal_approx(was) and fresh != null, "%s: and after 3 more ticks, with the new ticks recorded too" % label, "%s, %s" % [later, fresh])
			for i in 10:
				game.tick({})
		game.queue_free()
		await get_tree().process_frame
	_completed += 1


## A networked client's game never ticks, and its weapons are stamped with the predicted tick. The HELLO of a re-tier went 66 -> 44 -> 66
## and left the next shot minutes ahead: no flash and no kick, while the server fired every shot (seen in a real match).
func _client_shots_survive() -> void:
	_entered += 1
	var game := _small_game("Arena_retier_client")
	var net := GSNetManager.new()
	add_child(net)
	net.config = GSNetConfig.new()
	net.clock = GSNetClock.new()
	var bridge := FcNetBridge.new()
	add_child(bridge)
	bridge.game = game
	bridge.net = net
	var predicted := 260000
	bridge._tick = predicted
	var arsenal: Object = game.player_for(100).arsenal
	_check(game.current_tick() < 100, "a client's game does not tick")
	for rate: int in [44, 66, 33]:
		var old := game.tick_rate
		arsenal.set(&"_next_use_tick", predicted + old)
		bridge._adopt_tick_rate(rate)
		_check(game.tick_rate == rate, "the client adopts %d Hz" % rate)
		var wait := int(arsenal.get(&"_next_use_tick")) - predicted
		_check(absi(wait - rate) <= 1, "%d Hz: a shot 1 s away is still 1 s away" % rate, "%d ticks" % wait)
	bridge.game = null
	bridge.net = null
	bridge.queue_free()
	net.queue_free()
	game.queue_free()
	await get_tree().process_frame
	_completed += 1


## The ring's samples and the kills are on one clock, so a clip still covers a kill after a re-tier, down and back up.
func _kill_views_survive() -> void:
	_entered += 1
	var game := _small_game("Arena_retier_killview")
	# A victim already respawned is sent no clip, and instant respawn is the default.
	game.config.respawn_delay_sec = -1.0
	var server := game.make_killview_server() as FcKillViewServer
	var holder := KillViewHolder.new()
	holder.killview = server
	for rate: int in [66, 44, 66]:
		var old := game.tick_rate
		if rate != old:
			server._held[7] = game.current_tick() + old
			game.set_tick_rate(rate)
			FcTickRescale.apply(game, old, rate, holder)
			_check(server.tick_rate == rate and int(server._held[7]) == game.current_tick() + rate, "%d Hz: a held respawn keeps its second" % rate)
			server._held.clear()
		var clips := 0
		var noted := false
		for i in rate * 8:
			game.tick({})
			server.record_tick(game.current_tick(), game.tick_rate, game.sim_sec())
			if i == rate * 4:
				noted = server.note_kill(100, 101, game.sim_sec()).ok
			for ready: Dictionary in server.collect(game.sim_sec(), game.current_tick()):
				var flat: PackedFloat32Array = ready["clip"]["f"]
				if flat[0] < 0.0 and flat[flat.size() - GSKillViewRing.STRIDE] >= 0.0:
					clips += 1
		_check(noted and clips == 1, "%d Hz: a kill is sent with the killer's view around it" % rate, str(clips))
	game.queue_free()
	await get_tree().process_frame
	_completed += 1


## Stands in for the bridge, which holds the kill view's server.
class KillViewHolder:
	extends RefCounted
	var killview: Object = null


func _knobs() -> void:
	_entered += 1
	FcTickRetier.min_sec = 20.0
	FcTickRetier.over_sec = 10.0
	FcTickRetier.enabled = true
	var r := FcTickRetier.new()
	r._since = 0.0  # what apply() leaves after a re-tier
	_check(r.step(SPEC, 65, 66, 66, false, 1.0) == 0, "min_sec holds a re-tier that is too soon after the last one")
	_check(r.step(SPEC, 65, 66, 66, false, 25.0) == 22, "and lets it through once the wait has passed")
	FcTickRetier.min_sec = 0.0
	FcTickRetier.enabled = false
	_check(FcTickRetier.new().step(SPEC, 65, 66, 66, false, 1.0) == 0, "sv_retier 0 never re-tiers")
	FcTickRetier.enabled = true
	FcTickRetier.over_sec = 0.0
	var o := FcTickRetier.new()
	var got := 0
	for i in 30:
		got = maxi(got, o.step(SPEC, 20, 66, 66, true, 1.0))
	_check(got == 0, "sv_retier_over_sec 0 never steps down for load")
	_check(FcTickRetier.tier_rate("", 65, 66) == 66 and FcTickRetier.tier_rate("garbage", 65, 66) == 66, "an empty or broken table keeps the default rate")
	_completed += 1


## Feeds [param n] ticks of [param usec] each into the retier's ring.
func _feed(r: FcTickRetier, n: int, usec: int) -> void:
	for i in n:
		r.note_usec(usec)


func _ladder() -> void:
	_entered += 1
	FcTickRetier.enabled = true
	FcTickRetier.min_sec = 0.0
	FcTickRetier.over_sec = 10.0
	FcTickRetier.ladder = "22,66,33,44,5,33"
	FcTickRetier.headroom = 0.8
	FcTickRetier.quantile = 0.95
	FcTickRetier.up_sec = 30.0
	FcTickRetier.retry_sec = 120.0
	var r := FcTickRetier.new()
	_check(r.rungs(FcTickRetier.ladder) == [66, 44, 33, 22], "the ladder is sorted high to low, repeats and rates the game cannot run dropped", str(r.rungs(FcTickRetier.ladder)))
	_check(FcTickRetier.fits(0.012, 66) and not FcTickRetier.fits(0.013, 66), "a rung fits while p95 stays under headroom of its length (0.8 x 15.15 ms = 12.1 ms)")
	_check(r.cost_sec(66) < 0.0, "no cost is claimed before there are ticks")
	_feed(r, 100, 8000)
	_check(r.cost_sec(66) < 0.0, "nor before 4 s of ticks at this rate")
	_feed(r, 200, 8000)
	_feed(r, 10, 30000)
	_check(absf(r.cost_sec(66) - 0.008) < 0.0001, "p95 ignores the slowest 5% of ticks", str(r.cost_sec(66)))
	_feed(r, 100, 30000)
	_check(absf(r.cost_sec(66) - 0.030) < 0.0001, "and sees a tail that is more than 5%", str(r.cost_sec(66)))
	var ring_ok := true
	for i in 3000:
		r.note_usec(9000)
	ring_ok = r._ring_n == FcTickRetier.RING and absf(r.cost_sec(66) - 0.009) < 0.0001
	_check(ring_ok, "the ring holds the last %d ticks and forgets older ones" % FcTickRetier.RING)
	# 64 players at 66 Hz, cost 21 ms: over; 44 Hz (period 22.7 ms, 18.2 ms to use) does not fit, 33 Hz (24.2 ms) does.
	var d := FcTickRetier.new()
	_check(d.step(SPEC, 64, 66, 66, false, 1.0, -1.0) == 0, "with a ladder and no measured cost the rate stays (the table is not a guess to act on)")
	var got := 0
	for i in 12:
		got = d.step(SPEC, 64, 66, 66, false, 1.0, 0.021)
		if got != 0:
			break
	_check(got == 33, "21 ms ticks at 66 Hz for 10 s step to the highest rung that fits, 33 Hz", str(got))
	var low := FcTickRetier.new()
	got = 0
	for i in 12:
		got = low.step(SPEC, 64, 44, 66, false, 1.0, 0.040)
		if got != 0:
			break
	_check(got == 22, "40 ms ticks fit no rung: the lowest, 22 Hz", str(got))
	_check(low.step(SPEC, 64, 22, 66, false, 1.0, 0.040) == 0, "nothing is below the lowest rung")
	# Step up only after up_sec of fitting, never above a ceiling, and not for a cost that does not fit.
	var u := FcTickRetier.new()
	var up := 0
	for i in 29:
		up = maxi(up, u.step(SPEC, 64, 22, 66, false, 1.0, 0.015))
	_check(up == 0, "a higher rung that fits is not taken before 30 s")
	_check(u.step(SPEC, 64, 22, 66, false, 3.0, 0.015) == 44, "after 30 s it steps up to the highest that fits (44 Hz: 0.8 x 22.7 ms = 18 ms)")
	var w := FcTickRetier.new()
	got = 0
	for i in 40:
		got = maxi(got, w.step(SPEC, 64, 22, 66, false, 1.0, 0.025))
	_check(got == 0, "a cost that fits no higher rung never steps up")
	# A step down holds the ceiling for retry_sec.
	var h := FcTickRetier.new()
	for i in 12:
		got = h.step(SPEC, 64, 66, 66, false, 1.0, 0.0183)
	_check(h._ceiling == 33, "a step down for load sets the ceiling")
	got = 0
	for i in 60:
		got = maxi(got, h.step(SPEC, 64, 33, 66, false, 1.0, 0.012))
	_check(got == 0, "the cost fits 66 Hz again but the ceiling holds it for 120 s")
	for i in 100:
		got = maxi(got, h.step(SPEC, 64, 33, 66, false, 1.0, 0.012))
	_check(got == 66, "and after the hold the step up is taken", str(got))
	_backoff(h)
	_new_map()
	_relief()
	FcTickRetier.up_sec = 0.0
	var z := FcTickRetier.new()
	got = 0
	for i in 60:
		got = maxi(got, z.step(SPEC, 64, 22, 66, false, 1.0, 0.005))
	_check(got == 0, "sv_retier_up_sec 0 never steps up")
	FcTickRetier.up_sec = 30.0
	FcTickRetier.ladder = ""
	_check(FcTickRetier.new().rungs("").is_empty(), "an empty ladder is the table-only behaviour")
	_completed += 1

## A map that stepped the rate down does not hold the next one there (surf_japan_ptad left surf_legends at 22 Hz).
func _new_map() -> void:
	var r := FcTickRetier.new()
	r.note_map(1)
	var got := 0
	for i in 12:
		got = maxi(got, r.step(SPEC, 32, 66, 66, false, 1.0, 0.040))
	_check(got == 22 and r._ceiling == 22, "a heavy map steps down to 22 Hz and holds it", str(got))
	_feed(r, 300, 40000)
	r._since = 0.0  # what apply() leaves
	r.note_map(1)
	_check(r._ceiling == 22 and r.cost_sec(22) > 0.0, "the same map keeps the hold")
	r.note_map(2)
	_check(r._ceiling == 0 and r._downs == 0 and r.cost_sec(22) < 0.0, "a new map forgets the hold and the old map's costs")
	got = 0
	for i in 9:
		got = maxi(got, r.step(SPEC, 32, 22, 66, false, 1.0, 0.006))
	_check(got == 0, "one that fits is still watched for 10 s", str(got))
	got = r.step(SPEC, 32, 22, 66, false, 2.0, 0.006)
	_check(got == 66, "then goes straight back to 66 Hz with the player count unchanged", str(got))


## A spike's hold ends when the cost falls well under what forced it, and a much smaller count forgets the big one's ticks.
func _relief() -> void:
	var r := FcTickRetier.new()
	for i in 12:
		var _down := r.step(SPEC, 32, 66, 66, false, 1.0, 0.030)
	var got := 0
	for i in 40:
		got = maxi(got, r.step(SPEC, 32, 22, 66, false, 1.0, 0.015))
	_check(got == 44, "half the cost that forced a step down lifts its hold before the retry time", str(got))
	for i in 12:
		var _down := r.step(SPEC, 32, 44, 66, false, 1.0, 0.030)
	got = 0
	for i in 40:
		got = maxi(got, r.step(SPEC, 32, 22, 66, false, 1.0, 0.015))
	_check(got == 0, "only once per player count: a load that comes and goes waits out the hold", str(got))
	var c := FcTickRetier.new()
	var _first := c.step(SPEC, 64, 22, 66, false, 1.0, 0.040)
	_feed(c, 300, 40000)
	var _fewer := c.step(SPEC, 32, 22, 66, false, 1.0, 0.040)
	_check(c.cost_sec(22) < 0.0, "64 bots down to 32 forgets the 64-bot ticks")
	got = 0
	for i in 11:
		got = maxi(got, c.step(SPEC, 32, 22, 66, false, 1.0, 0.006))
	_check(got == 66, "and climbs after the short wait", str(got))


## A steady count cannot flap: each further step down doubles the hold, a changed count starts over.
func _backoff(h: FcTickRetier) -> void:
	for i in 12:
		var _down := h.step(SPEC, 64, 66, 66, false, 1.0, 0.0183)
	var got := 0
	for i in 200:
		got = maxi(got, h.step(SPEC, 64, 33, 66, false, 1.0, 0.012))
	_check(got == 0, "after a second step down 200 s is still held")
	for i in 70:
		got = maxi(got, h.step(SPEC, 64, 33, 66, false, 1.0, 0.012))
	_check(got == 66, "and 240 s lifts it", str(got))
	var _moved := h.step(SPEC, 63, 66, 66, false, 1.0, 0.012)
	_check(h._downs == 0, "a changed count forgets the step downs")
	FcTickRetier.enabled = false
	_check(FcTickRetier.new().step(SPEC, 64, 66, 66, true, 100.0, 0.05) == 0, "sv_retier 0 holds the ladder still too")
	FcTickRetier.enabled = true


extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcTickRetier := preload("../game/fc_tick_retier.gd")

## A solo server picks its tick rate by player count, and keeps picking it: 3 bots then 64 bots mid-session moves 66 Hz to 33 Hz,
## ticks that outrun their length step one tier down, and the knobs (0 = off) hold it still. The rate reaches the engine, every player, the lag-comp ring and the rebuilt map.

const SPEC := "players<=32:66,<=64:33,else:22"
const SECTIONS := 4
const CHECKS := 44

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the tick rate follows the player count while the server runs")
	var saved := [FcTickRetier.enabled, FcTickRetier.min_sec, FcTickRetier.over_sec, FcTickRetier.rebuild_map, Engine.physics_ticks_per_second, FcTickRetier.ladder, FcTickRetier.headroom, FcTickRetier.up_sec, FcTickRetier.retry_sec]
	FcTickRetier.ladder = ""  # the first three sections are the table-only behaviour
	_decide()
	await _apply_mid_session()
	_knobs()
	_ladder()
	FcTickRetier.enabled = saved[0]
	FcTickRetier.min_sec = saved[1]
	FcTickRetier.over_sec = saved[2]
	FcTickRetier.rebuild_map = saved[3]
	Engine.physics_ticks_per_second = saved[4]
	FcTickRetier.ladder = saved[5]
	FcTickRetier.headroom = saved[6]
	FcTickRetier.up_sec = saved[7]
	FcTickRetier.retry_sec = saved[8]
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
	_completed += 1


func _apply_mid_session() -> void:
	_entered += 1
	FcTickRetier.rebuild_map = true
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
	_check(game.player_ids().size() == 64, "the rebuilt map kept all 64 players")
	game.tick({})
	game.tick({})
	_check(game.current_tick() > 0, "the game ticks on after the re-tier")
	_check(not r.apply(game, null, 33), "re-applying the same rate does nothing")
	_check(not r.apply(game, null, 10), "a rate outside 20-128 is refused")
	game.queue_free()
	await get_tree().process_frame
	_completed += 1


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
	FcTickRetier.up_sec = 30.0
	FcTickRetier.retry_sec = 120.0
	var r := FcTickRetier.new()
	_check(r.rungs(FcTickRetier.ladder) == [66, 44, 33, 22], "the ladder is sorted high to low, repeats and rates the game cannot run dropped", str(r.rungs(FcTickRetier.ladder)))
	_check(FcTickRetier.fits(0.012, 66) and not FcTickRetier.fits(0.013, 66), "a rung fits while p95 stays under headroom of its length (0.8 x 15.15 ms = 12.1 ms)")
	_check(r.cost_p95_sec(66) < 0.0, "no cost is claimed before there are ticks")
	_feed(r, 100, 8000)
	_check(r.cost_p95_sec(66) < 0.0, "nor before 4 s of ticks at this rate")
	_feed(r, 200, 8000)
	_feed(r, 10, 30000)
	_check(absf(r.cost_p95_sec(66) - 0.008) < 0.0001, "p95 ignores the slowest 5% of ticks", str(r.cost_p95_sec(66)))
	_feed(r, 100, 30000)
	_check(absf(r.cost_p95_sec(66) - 0.030) < 0.0001, "and sees a tail that is more than 5%", str(r.cost_p95_sec(66)))
	var ring_ok := true
	for i in 3000:
		r.note_usec(9000)
	ring_ok = r._ring_n == FcTickRetier.RING and absf(r.cost_p95_sec(66) - 0.009) < 0.0001
	_check(ring_ok, "the ring holds the last %d ticks and forgets older ones" % FcTickRetier.RING)
	# 64 players at 66 Hz, cost 21 ms: over; 44 Hz (period 22.7 ms, 18.2 ms to use) does not fit, 33 Hz (24.2 ms) does.
	var d := FcTickRetier.new()
	_check(d.step(SPEC, 64, 66, 66, false, 1.0, -1.0) == 33, "the table names the starting rate (64 players: 33 Hz)")
	var got := 0
	for i in 12:
		got = d.step(SPEC, 64, 66, 66, false, 1.0, 0.021)
		if got != 0:
			break
	_check(got == 33, "21 ms ticks at 66 Hz for 10 s step to the highest rung that fits, 33 Hz", str(got))
	var low := FcTickRetier.new()
	var _g := low.step(SPEC, 64, 22, 66, false, 1.0, -1.0)
	got = 0
	for i in 12:
		got = low.step(SPEC, 64, 44, 66, false, 1.0, 0.040)
		if got != 0:
			break
	_check(got == 22, "40 ms ticks fit no rung: the lowest, 22 Hz", str(got))
	_check(low.step(SPEC, 64, 22, 66, false, 1.0, 0.040) == 0, "nothing is below the lowest rung")
	# Step up only after up_sec of fitting, never above a ceiling, and not for a cost that does not fit.
	var u := FcTickRetier.new()
	var _s := u.step(SPEC, 64, 22, 66, false, 1.0, -1.0)
	var up := 0
	for i in 29:
		up = maxi(up, u.step(SPEC, 64, 22, 66, false, 1.0, 0.015))
	_check(up == 0, "a higher rung that fits is not taken before 30 s")
	_check(u.step(SPEC, 64, 22, 66, false, 3.0, 0.015) == 44, "after 30 s it steps up to the highest that fits (44 Hz: 0.8 x 22.7 ms = 18 ms)")
	var w := FcTickRetier.new()
	var _s2 := w.step(SPEC, 64, 22, 66, false, 1.0, -1.0)
	got = 0
	for i in 40:
		got = maxi(got, w.step(SPEC, 64, 22, 66, false, 1.0, 0.025))
	_check(got == 0, "a cost that fits no higher rung never steps up")
	# A step down holds the ceiling for retry_sec.
	var h := FcTickRetier.new()
	var _s3 := h.step(SPEC, 64, 66, 66, false, 1.0, -1.0)
	for i in 12:
		got = h.step(SPEC, 64, 66, 66, false, 1.0, 0.021)
	_check(h._ceiling == 33, "a step down for load sets the ceiling")
	got = 0
	for i in 60:
		got = maxi(got, h.step(SPEC, 64, 33, 66, false, 1.0, 0.012))
	_check(got == 0, "the cost fits 66 Hz again but the ceiling holds it for 120 s")
	for i in 100:
		got = maxi(got, h.step(SPEC, 64, 33, 66, false, 1.0, 0.012))
	_check(got == 66, "and after the hold the step up is taken", str(got))
	FcTickRetier.up_sec = 0.0
	var z := FcTickRetier.new()
	var _s4 := z.step(SPEC, 64, 22, 66, false, 1.0, -1.0)
	got = 0
	for i in 60:
		got = maxi(got, z.step(SPEC, 64, 22, 66, false, 1.0, 0.005))
	_check(got == 0, "sv_retier_up_sec 0 never steps up")
	FcTickRetier.up_sec = 30.0
	FcTickRetier.enabled = false
	_check(FcTickRetier.new().step(SPEC, 64, 66, 66, true, 100.0, 0.05) == 0, "sv_retier 0 holds the ladder still too")
	FcTickRetier.enabled = true
	FcTickRetier.ladder = ""
	_check(FcTickRetier.new().rungs("").is_empty(), "an empty ladder is the table-only behaviour")
	_completed += 1

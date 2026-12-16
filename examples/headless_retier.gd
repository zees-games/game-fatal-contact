extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcTickRetier := preload("../game/fc_tick_retier.gd")

## A solo server picks its tick rate by player count, and keeps picking it: 3 bots then 64 bots mid-session moves 66 Hz to 33 Hz,
## ticks that outrun their length step one tier down, and the knobs (0 = off) hold it still. The rate reaches the engine, every player, the lag-comp ring and the rebuilt map.

const SPEC := "players<=32:66,<=64:33,else:22"
const SECTIONS := 3
const CHECKS := 24

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the tick rate follows the player count while the server runs")
	var saved := [FcTickRetier.enabled, FcTickRetier.min_sec, FcTickRetier.over_sec, FcTickRetier.rebuild_map, Engine.physics_ticks_per_second]
	_decide()
	await _apply_mid_session()
	_knobs()
	FcTickRetier.enabled = saved[0]
	FcTickRetier.min_sec = saved[1]
	FcTickRetier.over_sec = saved[2]
	FcTickRetier.rebuild_map = saved[3]
	Engine.physics_ticks_per_second = saved[4]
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

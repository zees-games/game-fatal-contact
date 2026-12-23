extends "headless_match_streaks_and_lag.gd"

## The optional respawn delay (docs/modes.md) over a real match, and the Rail Rifle's slot icon.
## Its own suite on the match suites' helpers, so headless_match keeps its length and its count.

const DELAY_SECTIONS := 4
const DELAY_CHECKS := 21

const FcRespawnDelay := preload("../game/fc_respawn_delay.gd")
const FcRespawnWire := preload("../game/fc_respawn_wire.gd")
const FcKnifeEvents := preload("../game/fc_knife_events.gd")

func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run_delay.call_deferred()

func _run_delay() -> void:
	print("game-fatal-contact headless respawn delay")
	print("")
	await _test_respawn_delay()
	_test_pick_and_wire()
	_test_countdown()
	_test_rail_icon()
	_report_sections(_entered, _completed, DELAY_SECTIONS, DELAY_CHECKS)

static func _near(a: float, b: float) -> bool:
	return absf(a - b) < 0.05

## Kills [param victim] and returns the respawn wait the queue holds for it, in seconds.
func _respawn_wait_after_kill(game: FcGame, killer: int, victim: int) -> float:
	_revive_victim(game, victim)
	_kill_through_combat(game, killer, victim)
	var queue := game.match_node.respawns
	if not queue.is_waiting(str(victim)):
		return -1.0
	return float(queue.ready_tick(str(victim)) - game.current_tick()) / float(TICK_RATE)

func _test_respawn_delay() -> void:
	_section("respawn delay: off keeps the mode's, fixed, range, per team, and the kill view cannot skip it")

	var game := _weapon_mode_game(FcMode.team_deathmatch(50), [970, 971, 972, 973])
	if game == null:
		_check(false, "a respawn delay game sets up")
		return
	var d: FcRespawnDelay = game.respawn_delay
	var waits: Array[String] = []
	game.respawn_wait_started.connect(func(v: int, sec: float) -> void: waits.append("%d:%.2f" % [v, sec]))
	var killer := 970
	var killer_team := game.team_of(killer)
	var enemy := 0
	var friend := 0
	for id in [971, 972, 973]:
		if game.team_of(id) != killer_team and enemy == 0:
			enemy = id
		elif game.team_of(id) == killer_team and friend == 0:
			friend = id
	if not _check(enemy != 0 and friend != 0, "the game has two teams with a player on each"):
		remove_child(game)
		game.queue_free()
		return

	_check(not d.active() and d.pick(1, enemy, 5) < 0.0, "nothing set means no delay of its own")
	var off := _respawn_wait_after_kill(game, killer, enemy)
	_check(_near(off, 0.2) and waits.is_empty(), "all 0 leaves the mode's delay and tells no client (%.2f)" % off)

	d.min_sec = 2.0
	var fixed := _respawn_wait_after_kill(game, killer, enemy)
	_check(_near(fixed, 2.0) and waits.size() == 1, "a min with no max is a fixed wait (%.2f)" % fixed)
	d.max_sec = 2.0
	_check(_near(_respawn_wait_after_kill(game, killer, enemy), 2.0), "min equal to max is a fixed wait")

	d.min_sec = 1.0
	d.max_sec = 3.0
	var ranged := _respawn_wait_after_kill(game, killer, enemy)
	_check(ranged >= 0.95 and ranged <= 3.05, "a kill is held for a time inside the range (%.2f)" % ranged)
	d.min_sec = 2.0
	d.max_sec = 0.0
	d.team_min[game.team_of(enemy)] = 5.0
	_check(_near(_respawn_wait_after_kill(game, killer, enemy), 5.0), "a team's own min overrides the global one")
	_check(_near(_respawn_wait_after_kill(game, enemy, friend), 2.0), "and the other team keeps the global one")
	d.team_min[game.team_of(enemy)] = 0.0
	_check(_near(_respawn_wait_after_kill(game, killer, enemy), 2.0), "a team value of 0 falls through to the global one")
	d.team_max[game.team_of(enemy)] = 8.0
	var team_range := _respawn_wait_after_kill(game, killer, enemy)
	_check(team_range >= 1.95 and team_range <= 8.05, "min and max fall through separately (%.2f)" % team_range)
	d.team_max.clear()

	_check(waits.size() >= 2 and waits[0].begins_with("%d:" % enemy), "the game announces each wait it sets")

	var held := _respawn_wait_after_kill(game, killer, enemy)
	var skipped := game._release_held_respawn(enemy)
	_check(not skipped.ok and game.match_node.respawns.is_waiting(str(enemy)) and not game.player_for(enemy).is_alive(),
		"a kill view skip before the wait is over does not respawn (%.2f)" % held)
	d.floors[enemy] = game.current_tick()
	_check(game._release_held_respawn(enemy).ok and game.player_for(enemy).is_alive(), "once the wait is over it does")

	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	_done()

func _test_pick_and_wire() -> void:
	_section("respawn delay: the pick inside a range, and the wait on the wire")
	const enemy := 971
	var d := FcRespawnDelay.new()
	d.min_sec = 1.0
	d.max_sec = 3.0
	var lo := 99.0
	var hi := 0.0
	for tick in range(200):
		var sec := d.pick(1, enemy, tick)
		lo = minf(lo, sec)
		hi = maxf(hi, sec)
	_check(lo >= 1.0 and hi <= 3.0 and hi - lo > 1.0, "a range picks inside it and spreads over it (%.2f to %.2f)" % [lo, hi])
	_check(d.pick(1, enemy, 7) == d.pick(1, enemy, 7), "the pick is the same for the same victim and tick")
	d.min_sec = 0.0
	d.max_sec = 2.0
	_check(d.pick(1, enemy, 3) >= 0.0 and d.pick(1, enemy, 3) <= 2.0, "a max alone picks between 0 and it")

	var reader := GSNetReader.new(FcRespawnWire.write_wait(enemy, 2.5))
	var kind := FcKnifeEvents.read_more(reader)
	var wire := FcRespawnWire.read_wait(reader)
	_check(kind == FcKnifeEvents.More.RESPAWN_WAIT and bool(wire["ok"]) and int(wire["victim"]) == enemy and _near(float(wire["sec"]), 2.5),
		"the wait crosses the wire as a MORE sub-kind")
	_done()

func _test_countdown() -> void:
	_section("respawn delay: the client's countdown and its text")
	const enemy := 971
	const friend := 972
	var client := FcRespawnDelay.new()
	client.note(enemy, 30.0)
	_check(client.remaining(enemy) > 0.0 and client.remaining(friend) == 0.0, "the client counts the wait down for its own player only")
	_check(client.countdown_text(2.31, "") == "Respawn in 2.4" and client.countdown_text(2.31, "Killed by A") == "Killed by A\nRespawn in 2.4",
		"the countdown shows tenths, under the death text when there is one")
	_check(client.countdown_text(1.0, "Killed by B") == "Killed by B\nRespawn in 1.0", "a new time and a new killer rebuild the text")
	_done()

func _test_rail_icon() -> void:
	_section("the Rail Rifle's slot icon")
	var rail := FcWeaponIcons.shared.texture(&"charge_rifle") as AtlasTexture
	var stock := GSWeaponIcons.stock().texture_for(FcWeaponIcons.RAIL_TAG) as AtlasTexture
	_check(rail != null and stock != null and rail.region == stock.region, "the Rail Rifle's slot icon is the dark scoped energy rifle, not the olive bullpup")
	_done()

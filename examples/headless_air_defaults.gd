extends "fc_server_suite.gd"

const FcPlayer := preload("../game/fc_player.gd")
const FcContent := preload("../game/fc_content.gd")
const FcAir := preload("../game/fc_air.gd")
const FcTestPorts := preload("test_ports.gd")

## What a dedicated server ships with: bullets that fly, random weather and wind, no disasters; and what the
## operator's cvars do to each. `headless_ballistics` fires the shots, both ways.

const SERVER_DIR := "user://fc_air_defaults"
const SECTIONS := 5
const CHECKS := 31


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: bullets, weather, wind and disasters as shipped")
	GSPaths.remove_tree(SERVER_DIR)
	if await _boot_server("Air", FcTestPorts.free_port(), SERVER_DIR, 64):
		_test_bullets()
		_test_time_to_kill()
		_test_weather()
		_test_late_joiner()
		_test_disasters()
	_teardown()
	GSPaths.remove_tree(SERVER_DIR)
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _flying() -> int:
	var count := 0
	for id in FcPlayer.weapon_catalogue().ids():
		var def := FcPlayer.weapon_catalogue().get_def(id)
		if def.tuning is GSWeaponBallistics and GSWeaponBallisticsRules.simulates(_game.combat_feel.ballistics, def.tuning):
			count += 1
	return count


func _test_bullets() -> void:
	_section("bullets")
	_check(_game.combat_feel.ballistics.enabled, "sv_ballistics_enabled is on by default")
	var flying := _flying()
	_check(flying > 0, "guns fire bullets that fly (%d)" % flying)
	_cmd("sv_ballistics_enabled 0")
	_check(not _game.combat_feel.ballistics.enabled and _flying() == 0, "0 makes every gun hitscan again")
	_check(not _server.console.find_cvar("sv_ballistics").get_bool(), "the replicated sv_ballistics follows it")
	_cmd("sv_ballistics_enabled 1")
	_check(_flying() == flying, "1 brings the bullets back")
	_done()


## Body shots to take 100 health at [param dist] metres. A bullet that flies loses its own class's falloff on top of
## the damage type's, which is all a hitscan shot loses.
func _shots(tuning: GSWeaponBallistics, dist: float, flies: bool) -> int:
	var type := FcContent.bullet()
	var far := clampf((dist - type.falloff_start) / (type.falloff_end - type.falloff_start), 0.0, 1.0)
	var each := tuning.damage * maxi(tuning.pellets, 1) * lerpf(1.0, type.falloff_floor, far)
	if flies:
		each *= GSWeaponTrajectory.falloff(tuning, dist)
	return ceili(100.0 / maxf(each, 0.01))


func _test_time_to_kill() -> void:
	_section("shots to kill, flying against hitscan")
	var guns := 0
	var worst_near := 0
	var worst_mid := 0
	for dist: float in [10.0, 30.0, 60.0, 100.0, 200.0]:
		var more := PackedStringArray()
		guns = 0
		for id in FcPlayer.weapon_catalogue().ids():
			var tuning := FcPlayer.weapon_catalogue().get_def(id).tuning as GSWeaponBallistics
			if tuning == null or tuning.damage <= 0.0 or not GSWeaponBallisticsRules.simulates(_game.combat_feel.ballistics, tuning):
				continue
			guns += 1
			var before := _shots(tuning, dist, false)
			var extra := _shots(tuning, dist, true) - before
			if extra > 0:
				more.append("%s %d>%d" % [id, before, before + extra])
			if dist <= 10.0:
				worst_near = maxi(worst_near, extra)
			elif dist <= 30.0:
				worst_mid = maxi(worst_mid, extra)
		print("    %3.0f m: %d of %d guns need more shots: %s" % [dist, more.size(), guns, ", ".join(more.slice(0, 8))])
	_check(guns > 0, "%d guns compared" % guns)
	_check(worst_near == 0, "no gun needs another body shot at 10 m (%d)" % worst_near)
	_check(worst_mid <= 1, "and none more than one at 30 m (%d)" % worst_mid)
	_done()


func _test_weather() -> void:
	_section("weather and wind")
	var air: Node = _game.air
	_check(air != null and air.clock != null, "the server has weather (gs-sim API 193)")
	if air == null or air.clock == null:
		return
	_check(air.weather == &"random" and air.wind_random and air.wind_speed < 0.0, "weather and wind are random by default")
	var kinds := {}
	var winds := {}
	for i in 40:
		air.new_round()
		kinds[air.kind] = true
		winds[snappedf(air.wind.length(), 0.01)] = true
	_check(kinds.size() >= 3, "rounds get different weather (%d kinds in 40)" % kinds.size())
	_check(winds.size() >= 10, "and different wind (%d speeds in 40)" % winds.size())
	_cmd("sv_weather snow")
	air.new_round()
	_check(air.kind == &"snow" and air.snow_depth() == 0.0, "a round starts on bare ground")
	air.clock.step(float(64 * 60), null)
	var lying: float = air.snow_depth()
	_check(lying > 0.0, "snow settles (%.2f after a minute)" % lying)
	air.new_round()
	_check(air.snow_depth() == 0.0, "and is gone the next round")
	_cmd("sv_wind_speed 12")
	_cmd("sv_wind_gust 0")
	_check(absf(air.wind.length() - 12.0) < 0.5, "sv_wind_speed 12 blows at 12 m/s (%.1f)" % air.wind.length())
	_cmd("sv_weather map")
	air.new_round()
	_check(GSWeatherRandom.KINDS.has(air.kind) and GSWeatherClimate.CLIMATES.has(air.climate()),
		"sv_weather map rolls a kind for the map's climate (%s, %s)" % [air.climate(), air.kind])
	air._climates[String(_game.map.id)] = GSWeatherClimate.INDOOR
	air.new_round()
	_check(air.kind == &"clear", "an indoor map is always clear")
	air._climates.clear()
	_cmd("sv_weather off")
	_check(air.kind == &"off" and air.snow_depth() == 0.0, "sv_weather off clears the sky")
	_done()


func _test_late_joiner() -> void:
	_section("a late joiner")
	var air: Node = _game.air
	if air == null or air.clock == null:
		return
	_cmd("sv_wind_speed -1")
	_cmd("sv_wind_gust -1")
	_cmd("sv_weather blizzard")
	var rolled_at := 100000.0
	air.clock.step(rolled_at, null)
	air.new_round()
	var now := rolled_at + 64.0 * 45.0
	air.clock.step(now, null)
	var w := GSNetWriter.new()
	air.write(w)
	var theirs: Node = FcAir.new()
	theirs.authority = false
	theirs.game = _game
	theirs.adopt(GSNetReader.new(w.to_bytes()))
	theirs.clock.step(now, null)
	_check(theirs.kind == air.kind and theirs.weather_seed == air.weather_seed, "has the server's weather (%s)" % theirs.kind)
	_check(theirs.wind.distance_to(air.wind) < 0.05, "the same wind (%s, %s)" % [theirs.wind, air.wind])
	_check(absf(theirs.snow_depth() - air.snow_depth()) < 0.01, "the same snow (%.3f)" % theirs.snow_depth())
	air.clock.step(now + 640.0, null)
	theirs.clock.step(now + 640.0, null)
	_check(theirs.wind.distance_to(air.wind) < 0.05, "and still the same wind ten seconds on")
	theirs.free()
	_done()


func _test_disasters() -> void:
	_section("disasters")
	var air: Node = _game.air
	_check(not air.disasters_on and air.disasters == null, "none by default, and nothing of them is made")
	_check(air.disaster_frequency == 1.0, "sv_disasters_frequency is 1")
	_cmd("sv_disasters 1")
	_check(air.disasters_on and air.disasters != null, "sv_disasters 1 starts them")
	var manager: Node = air.disasters.manager
	var began: Variant = manager.start(&"tornado", {"position": manager.play_bounds().get_center()})
	_check(began.ok and manager._events.size() == 1, "a tornado runs (%s)" % began)
	_check(manager.world_node() != null and manager.play_bounds().has_volume(), "it has a world to stand in and the map's bounds")
	_cmd("sv_disasters 0")
	_check(not air.disasters_on, "0 stops them")
	_check(manager._events.is_empty(), "and the tornado is gone")
	_done()

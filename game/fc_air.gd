extends Node
## The match's weather and wind, one node on each end, made by [method FcGame.make_air].
##
## The server rolls a seed for each round (`sv_weather`, `sv_wind_*`) and [signal changed] tells the wire; every end
## builds the same document from that seed, so the wind that moves a bullet is one function of the seconds since the
## roll, on the server and in each client's mirror. What is drawn and heard of it is `fc_weather_view.gd`'s.
## The seconds, the gusts and the snow's depth run in gs-sim's GSSimMatchAir ([member clock]), which the server's tick
## and the client's mirrors step; a build whose gs-sim lacks it (before API 193) has no weather and still air.
## Disasters are `fc_disasters.gd`, made the first time they are on or a server announces one.

const FcPaths := preload("fc_paths.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const DISASTERS_SCRIPT := "res://game/fc_disasters.gd"
const DISASTERS_ADDON := "res://addons/natural_disasters/runtime/gs_disaster_manager.gd"

const CLOCK := &"GSSimMatchAir"
## Seconds a density of 1 takes to cover the ground. The snow cover's own pace, so a late joiner's depth agrees.
const SNOW_FILL_SEC := 180.0

## The weather or the wind is another one now.
signal changed()
## A disaster message for every client. Server side.
signal disaster_said(msg: Dictionary)
## The disasters node was made.
signal disasters_made()

## The FcGame. Untyped so this file does not preload the scripts that lead to it.
var game = null
## True on a server and offline, where the weather is rolled.
var authority := true:
	set(value):
		authority = value
		if clock != null:
			clock.authority = value
## GSSimMatchAir, or null without it. The tick calls its `step(tick, bullets)` itself.
var clock: RefCounted = null

# What the operator set.
var weather: StringName = GSWeatherRandom.RANDOM
var intensity := 1.0
## New weather this often within a round, so rain comes and goes.
var change_sec := 240.0
var fixed_seed := 0
var wind_speed := -1.0
var wind_dir := -1.0
var wind_gust := -1.0
var wind_random := true
var disasters_on := false
var disaster_frequency := 1.0
## sv_time_of_day: "map" (the map's own light), dawn, day, dusk, night or an hour 0..24.
var time_of_day := "map"
## Real seconds a full day takes; 0 stands still.
var time_cycle_sec := 0.0
## The brightness of the whole level: 1 the map's own.
var light_level := 1.0

## The hour when it was last set or told (below zero: the map's light), and when that was in msec.
var _hour := -1.0
var _hour_at := 0

const HOURS := {"map": -1.0, "dawn": 6.5, "day": 13.0, "dusk": 17.5, "night": 0.0}

# What is blowing now.
var weather_seed := 0
## The rolled kind, never "random"; &"off" for no weather and still air.
var kind: StringName = &"off"
var doc: Dictionary = {}
## How much rain water stands, 0..1.
var puddle_level := 0.0
var wind: Vector3:
	get:
		return clock.wind() if clock != null else Vector3.ZERO
## The manager, director and hooks, or null.
var disasters: Node = null

var _rate := 0.0
## Map id to its climate: a world document is megabytes, so it is read once.
var _climates := {}
## The arguments of the last roll, for the wire: seed, kind, intensity, wind speed, direction and gust.
var _told: Array = [0, &"off", 0.0, 0.0, -1.0, -1.0]


func _init() -> void:
	if ClassDB.class_exists(CLOCK):
		clock = ClassDB.instantiate(CLOCK)
		clock.authority = authority
		clock.reroll_due.connect(func() -> void: _roll(randi_range(1, 0x7fffffff)))


## The hour now, 0..24, or below zero for the map's own light.
func hour_now() -> float:
	if _hour < 0.0 or time_cycle_sec <= 0.0:
		return _hour
	return fposmod(_hour + float(Time.get_ticks_msec() - _hour_at) * 0.024 / time_cycle_sec, 24.0)


# The cvars' time becomes the running hour. A cycle from "map" starts at noon.
func _set_sky() -> void:
	var hour: float = HOURS.get(time_of_day, time_of_day.to_float() if time_of_day.is_valid_float() else -1.0)
	if hour < 0.0 and time_cycle_sec > 0.0:
		hour = 12.0
	_hour = fposmod(hour, 24.0) if hour >= 0.0 else -1.0
	_hour_at = Time.get_ticks_msec()
	changed.emit()


## Rolls the first weather and follows the rounds and maps. Server side.
func begin(owner: Node) -> void:
	game = owner
	if clock == null:
		GSLog.info(&"fc.air", "this build's gs-sim has no GSSimMatchAir: no weather and still air")
	game.match_state_changed.connect(_on_match_state)
	game.map_changed.connect(func(_map: Variant) -> void: new_round())
	new_round()


## The weather and wind cvars, through FcModule's own `add_cvar`.
func bind_cvars(module: Object) -> void:
	var flags := GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY
	module.add_cvar("sv_weather", String(weather),
		"Weather of each round: off, random, map (what suits the map), clear, rain, storm, snow, blizzard or fog", flags).changed.connect(
		func(_old: String, text: String) -> void:
			weather = StringName(text.strip_edges().to_lower())
			reroll())
	module.add_cvar("sv_time_of_day", time_of_day,
		"Time of day: map (the map's own light), dawn, day, dusk, night or an hour 0 to 24", flags).changed.connect(
		func(_old: String, text: String) -> void:
			time_of_day = text.strip_edges().to_lower()
			_set_sky())
	module.add_cvar("sv_time_cycle_sec", String.num(time_cycle_sec),
		"Real seconds a full day takes; 0 = the time stands still", flags).with_min(0.0).changed.connect(
		func(_old: String, text: String) -> void:
			time_cycle_sec = maxf(text.to_float(), 0.0)
			_set_sky())
	module.add_cvar("sv_light_level", String.num(light_level),
		"Brightness of the whole level: 1 = the map's own, 0.1 very dark, 2 bright", flags).with_min(0.1).with_max(2.0).changed.connect(
		func(_old: String, text: String) -> void:
			light_level = clampf(text.to_float(), 0.1, 2.0)
			changed.emit())
	_number(module, "sv_weather_intensity", intensity, 0.0, "How heavy the weather is: 1 = as designed, 0 = none falls",
		func(v: float) -> void: intensity = v)
	_number(module, "sv_weather_change_sec", change_sec, 0.0, "Seconds between new weather within a round; 0 = one weather a round",
		func(v: float) -> void: change_sec = v)
	_number(module, "sv_weather_seed", fixed_seed, 0.0, "Seed of the weather and wind; 0 = a new one each round",
		func(v: float) -> void: fixed_seed = int(v))
	_number(module, "sv_wind_speed", wind_speed, -1.0, "Wind speed in m/s; -1 = as rolled with the weather",
		func(v: float) -> void: wind_speed = v)
	_number(module, "sv_wind_dir", wind_dir, -1.0, "Where the wind goes, degrees clockwise from north; -1 = as rolled",
		func(v: float) -> void: wind_dir = v)
	_number(module, "sv_wind_gust", wind_gust, -1.0, "How much the wind gusts, 0 to 1; -1 = as rolled",
		func(v: float) -> void: wind_gust = v)
	_number(module, "sv_wind_random", 1.0 if wind_random else 0.0, 0.0, "1 = every round rolls its wind, 0 = still air unless sv_wind_speed is set",
		func(v: float) -> void: wind_random = v != 0.0)
	module.add_cvar("sv_disasters", "1" if disasters_on else "0",
		"Natural disasters (tornado, earthquake, thunderstorm, blizzard, gale) at random times and places", flags) \
		.with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, text: String) -> void:
			disasters_on = text.to_int() != 0
			sync_disasters())
	module.add_cvar("sv_disasters_frequency", String.num(disaster_frequency),
		"How often disasters come: 2 = twice as often, 0 = never by themselves", flags).with_min(0.0).changed.connect(
		func(_old: String, text: String) -> void:
			disaster_frequency = text.to_float()
			sync_disasters())


func _number(module: Object, cvar: String, value: float, least: float, help: String, set_fn: Callable) -> void:
	module.add_cvar(cvar, String.num(value), help, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY) \
		.with_min(least).changed.connect(func(_old: String, text: String) -> void:
			set_fn.call(text.to_float())
			reroll())


func _on_match_state(_from: int, to: int) -> void:
	if to == GSMatch.State.LIVE:
		new_round()


## New weather on bare ground.
func new_round() -> void:
	if clock != null:
		clock.depth_at_start = 0.0
	_roll(_new_seed())
	if disasters != null:
		disasters.round_started()


## The same seed under the operator's new settings; the snow that lies stays.
func reroll() -> void:
	if not authority or game == null or clock == null:
		return
	clock.depth_at_start = snow_depth()
	_roll(fixed_seed if fixed_seed > 0 else weather_seed)


func _new_seed() -> int:
	return fixed_seed if fixed_seed > 0 else randi_range(1, 0x7fffffff)


func _roll(next_seed: int) -> void:
	var speed := wind_speed
	if speed < 0.0 and not wind_random:
		speed = 0.0
	var rolled := &"off"
	if weather == GSWeatherRandom.MAP:
		rolled = GSWeatherRandom.resolve(next_seed, weather, climate())
	elif weather != &"off":
		rolled = GSWeatherRandom.resolve(next_seed, weather)
	_take(next_seed, rolled, intensity, speed, wind_dir, wind_gust, 0.0)


## The climate of the map being played, from its manifest and drawn world ([GSWeatherClimate]); temperate without a map.
func climate() -> StringName:
	if game == null or game.map == null:
		return GSWeatherClimate.TEMPERATE
	var id := String(game.map.id)
	if not _climates.has(id):
		var path := String(game.map.manifest_path)
		var manifest := FcBspMap.read_manifest(path) if FileAccess.file_exists(path) else {}
		var world_path := FcBspMap.world_prefix(id, path.get_base_dir()) + ".json"
		var world := FcBspMap.read_manifest(world_path) if FileAccess.file_exists(world_path) else {}
		_climates[id] = GSWeatherClimate.detect(manifest, id, world)
		GSLog.info(&"fc.air", "%s is %s: sv_weather map rolls its weather" % [id, _climates[id]])
	return _climates[id]


## Everything after the roll, the same on both ends. [param since] is how long ago the roll was, in seconds.
func _take(next_seed: int, rolled: StringName, power: float, speed: float, dir: float, gust: float, since: float) -> void:
	if clock == null:
		return
	weather_seed = next_seed
	kind = rolled
	_told = [next_seed, rolled, power, speed, dir, gust]
	doc = {}
	_rate = -0.5
	var parsed: GSWeatherDoc = null
	# Weather off still blows when the operator names a speed: sv_wind_speed is a rule about bullets.
	if rolled != &"off" or speed > 0.0:
		doc = GSWeatherRandom.with_wind(
			GSWeatherRandom.roll(next_seed, rolled if rolled != &"off" else GSWeatherRandom.CLEAR, power), speed, dir, gust)
		_rate = GSWeatherRandom.snow_rate(doc)
		var read := GSWeatherDoc.parse(doc)
		if read.ok:
			parsed = read.value
		else:
			GSLog.result(&"fc.air", "the rolled weather", read)
	_set_puddles(doc.get("precipitation", {}), since)
	clock.take(parsed, _rate, since, change_sec, float(maxi(game.tick_rate, 1)) if game != null else 64.0)
	changed.emit()


## The rain water the weather wants, 0..1: the puddles drawn, and in gs-sim (312) the slow and splash on both ends.
## From gs-sim 316 they fill and dry over time, [param since] seconds after the roll.
# hot-script: rules once per weather roll
func _set_puddles(fall: Variant, since: float) -> void:
	puddle_level = 0.0
	if "kind" in fall and fall["kind"] == "rain":
		puddle_level = clampf(float(fall["density"]) / 2.0, 0.0, 1.0)
	if not ClassDB.class_exists(&"GSSimPuddles"):
		return
	if ClassDB.class_has_method(&"GSSimPuddles", &"drift_to"):
		ClassDB.class_call_static(&"GSSimPuddles", &"drift_to", puddle_level, since)  # perf-lint: allow dynamic_call once per weather roll
	else:
		ClassDB.class_call_static(&"GSSimPuddles", &"set_level", puddle_level)  # perf-lint: allow dynamic_call once per weather roll


## The rain water standing now.
# hot-script: hook every other second while the puddles fill or dry
func water_now() -> float:
	if ClassDB.class_has_method(&"GSSimPuddles", &"level"):
		return ClassDB.class_call_static(&"GSSimPuddles", &"level")  # perf-lint: allow dynamic_call every other second
	return puddle_level


## Seconds since the roll.
# native-twin: GSSimMatchAir.age
func age() -> float:
	return clock.age() if clock != null else 0.0


## How deep the snow lies now, 0..1.
# native-twin: GSSimMatchAir.snow_depth
func snow_depth() -> float:
	return clock.snow_depth() if clock != null else 0.0


## What the snow cover's rate should be.
func snow_rate() -> float:
	return _rate


# --- The wire ----------------------------------------------------------------


## The roll, its age and the snow on the ground, for a client. Read by [method adopt].
func write(w: GSNetWriter) -> void:
	w.write_uint(int(_told[0]), 32)
	w.write_string(String(_told[1]))
	for i in range(2, 6):
		w.write_float32(float(_told[i]))
	w.write_float32(age())
	w.write_float32(snow_depth())
	w.write_float32(hour_now())
	w.write_float32(time_cycle_sec)
	w.write_float32(light_level)


## Takes the server's weather. Client side.
func adopt(reader: GSNetReader) -> void:
	var next_seed := reader.read_uint(32)
	var rolled := StringName(reader.read_string(32))
	var told := PackedFloat32Array()
	for i in 6:
		told.append(reader.read_float32())
	var hour := reader.read_float32()
	var cycle := reader.read_float32()
	var level := reader.read_float32()
	if not reader.ok() or clock == null:
		return
	_hour = hour
	_hour_at = Time.get_ticks_msec()
	time_cycle_sec = cycle
	light_level = level
	# The depth told is now's: taken back to the roll, so snow_depth() reads the same here.
	_take(next_seed, rolled, told[0], told[1], told[2], told[3], told[4])
	clock.depth_at_start = told[5] - _rate * told[4] / SNOW_FILL_SEC
	changed.emit()


# --- Disasters -----------------------------------------------------------------


## Makes the disasters node when it is wanted and hands it the operator's settings.
func sync_disasters() -> void:
	if disasters == null and not disasters_on:
		return
	if need_disasters():
		disasters.configure(disasters_on, disaster_frequency)
		_watch_disasters()


## The clock steps the addon's nodes: the manager on every end, the director only while the operator wants disasters.
func _watch_disasters() -> void:
	if clock != null:
		clock.watch(disasters.manager, disasters.director if disasters_on else null)


## The disasters node, made now if there is none. False when the addon is not in this build.
func need_disasters() -> bool:
	if disasters != null:
		return true
	if not ResourceLoader.exists(DISASTERS_ADDON):
		GSLog.warn(&"fc.air", "natural_disasters is not in this build; sv_disasters does nothing")
		return false
	disasters = (load(FcPaths.rebase(DISASTERS_SCRIPT)) as GDScript).new()
	disasters.name = "Disasters"
	add_child(disasters)
	disasters.begin(game, authority, func(msg: Dictionary) -> void: disaster_said.emit(msg))
	_watch_disasters()
	disasters_made.emit()
	return true

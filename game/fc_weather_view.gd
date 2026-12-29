extends Node3D
## What this machine draws and plays of the match's weather: rain and snow in the air, fog, lightning, snow on the
## ground, the wind, and the shake of a disaster.
##
## `fc_air.gd` says what the weather is and how old it is; this turns it into the gs_weather nodes. A client makes one
## at its first level; gs-sim's GSSimMatchAirView drives them each drawn frame. The snow cover reads a map only when it snows.

## Imported maps' light is baked into this shader; its surfaces take snow all the same.
const MAP_SHADER: Shader = preload("../maps/fc_bsp_lightmapped.gdshader")
## gs-weather 5; an older one draws no puddles.
const PUDDLE_SHADER := "res://addons/gs_weather/runtime/gs_puddle_cover.gdshader"

## cl_weather_particles: how much rain and snow falls, 0 (none) to 2.
static var particles := 1.0
## cl_snow_cover: whether snow and rain water are drawn on the ground.
static var snow_cover := true
## cl_wind_volume: how loud the wind is, 0 to 1.
static var wind_volume := 1.0
static var _live: WeakRef = null

const AirSpace := preload("fc_air_space.gd")

var game = null  # perf-lint: allow untyped_var the FcGame; typing it would preload the scripts that lead here
var allow_flashes := true
## The client, whose `disaster_shake` takes the disasters' shake for the player's own camera offset.
var shaken: Object = null

var _air: Node = null
var _level: Node3D = null
var _weather: GSWeather = null
var _snow: GSSnowCover = null
## Rain water, by the same pick of the map's flat faces; null without the shader.
var _puddles: GSSnowCover = null
var _puddles_on := false
var _puddle_clock: Timer = null
var _wind: GSWindSound = null
var _snow_on := false
## The document on screen. A change of snow depth alone comes with the same one and must not start the rain anew.
var _drawn: Variant = null
## GSSimMatchAirView, or null before gs-sim API 193, where fc_air.gd rolls no weather to draw.
var _driver: Node = null
## A solid copy of an imported map without its sky box, which would keep the rain off the whole map.
var _open_sky: Node = null


static func bind_cvars(local: Object) -> void:
	local.call(&"add_var", &"cl_weather_particles", "How much rain and snow falls in the air, 0 (none) to 2 (twice as much).",
		func() -> Variant: return particles,
		func(v: Variant) -> Variant:
			particles = clampf(str(v).to_float(), 0.0, 2.0)
			_on_prefs_changed()
			return GSResult.success(particles))
	local.call(&"add_var", &"cl_snow_cover", "1 draws the snow and rain puddles on the ground, 0 leaves the map bare.",
		func() -> Variant: return 1 if snow_cover else 0,
		func(v: Variant) -> Variant:
			snow_cover = str(v).to_int() != 0
			_on_prefs_changed()
			return GSResult.success(1 if snow_cover else 0))
	local.call(&"add_var", &"cl_wind_volume", "How loud the wind is, 0 (silent) to 1.",
		func() -> Variant: return wind_volume,
		func(v: Variant) -> Variant:
			wind_volume = clampf(str(v).to_float(), 0.0, 1.0)
			_on_prefs_changed()
			return GSResult.success(wind_volume))


static func _on_prefs_changed() -> void:
	var view: Object = _live.get_ref() if _live != null else null
	if view != null:
		view.configure_prefs()


func _ready() -> void:
	_live = weakref(self)
	_weather = GSWeather.new()
	_weather.name = "Weather"
	_weather.fade_in = 2.0
	add_child(_weather)
	_snow = GSSnowCover.new()
	_snow.name = "SnowCover"
	_snow.snow_shaders = [MAP_SHADER]
	add_child(_snow)
	if ResourceLoader.exists(PUDDLE_SHADER):
		var puddles := GSSnowCover.new()
		puddles.snow_shaders = [MAP_SHADER]
		if &"cover_shader" in puddles:
			puddles.name = "PuddleCover"
			puddles.set(&"cover_shader", load(PUDDLE_SHADER))
			_puddles = puddles
			add_child(_puddles)
			_puddle_clock = Timer.new()
			_puddle_clock.wait_time = 2.0
			_puddle_clock.timeout.connect(_lay_puddles)
			add_child(_puddle_clock)
		else:
			puddles.free()
	_wind = GSWindSound.new()
	_wind.name = "Wind"
	if AudioServer.get_bus_index(&"SFX") >= 0:
		_wind.bus = &"SFX"
	add_child(_wind)
	if ClassDB.class_exists(&"GSSimMatchAirView"):
		_driver = ClassDB.instantiate(&"GSSimMatchAirView")
		_driver.name = "Driver"
		add_child(_driver)
	configure_prefs()


## The snow's material on one triangle in the vertex format its pieces have, for the cover's warm-up: its shader is
## otherwise compiled in the match, at the first snow (203 ms on staging).
func warm_items() -> Array[ArrayMesh]:
	var arrays: Array = []  # perf-lint: allow untyped_array the engine's surface format
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.BACK])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	var material := ShaderMaterial.new()
	material.shader = GSSnowCover.SHADER
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	if _puddles == null:
		return [mesh]
	var wet := ShaderMaterial.new()
	wet.shader = load(PUDDLE_SHADER)
	var pool := ArrayMesh.new()
	pool.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	pool.surface_set_material(0, wet)
	return [mesh, pool]


## Draws the weather on [param level], new in the tree under its own sky. [param owner] is the client's game.
func attach_level(owner: Node, level: Node3D) -> void:
	if game != owner:
		game = owner
		_air = null
		if not game.air_made.is_connected(_on_air_made):
			game.air_made.connect(_on_air_made)
	_level = level
	_snow_on = false
	_snow.clear()
	_puddles_on = false
	if _puddles != null:
		_puddles.clear()
	_drawn = null
	if _weather.has_method(&"rebind_sky"):  # Before gs-weather LEVEL 4 the sky is the map's.
		_weather.call(&"rebind_sky")
	_make_roof_layers()  # The copy is made here, under the map hold, not at the first rain.
	_on_air_made()


func _on_air_made() -> void:
	if _air == null and game.air != null:
		_air = game.air
		_air.changed.connect(_on_air_changed)
		if _driver != null:
			_driver.show(_air.clock, _weather, _wind, shaken, &"disaster_shake")
	_on_air_changed()


func configure_prefs() -> void:
	var cfg := GSWeatherConfig.new()
	cfg.density_scale = particles
	cfg.allow_flashes = allow_flashes
	_weather.apply_config(cfg)
	_wind.volume = wind_volume
	_drawn = null
	_on_air_changed()


## Everything again from the air: a new roll, a new sky or a setting.
func _on_air_changed() -> void:
	if _air == null or _level == null or not is_instance_valid(_level):
		return
	if _drawn == null or not is_same(_drawn, _air.doc):
		_drawn = _air.doc
		_weather.clear()
		_wet_lenses(_air.doc.get("precipitation", {}))
		_snow_underfoot(0.0)
		if not _air.doc.is_empty():
			var applied := _weather.apply(_air.doc)
			if not applied.ok:
				GSLog.result(&"fc.air", "drawing the weather", applied)
			build_roofs()
	if _weather.has_method(&"set_time_of_day"):
		_weather.call(&"set_time_of_day", _air.hour_now(), _air.time_cycle_sec, _air.light_level)
	var depth: float = _air.snow_depth()
	var rate: float = _air.snow_rate()
	_snow_underfoot(depth)
	_lay_puddles()
	if not snow_cover or (depth <= 0.0 and rate <= 0.0):
		_snow_on = false
		_snow.clear()
		return
	if not _snow_on:
		_snow_on = true
		_snow.attach(_level)
	_snow.depth = depth
	_snow.set_rate(rate)


## The rain water on the ground; cl_snow_cover takes it off with the snow. Its slow and splash stay, being rules.
# hot-script: hook once per change of the air, and every other second while they fill or dry
func _lay_puddles() -> void:
	if _puddles == null or _air == null or _level == null or not is_instance_valid(_level):
		return
	var water: float = _air.water_now()
	if absf(water - _air.puddle_level) < 0.01:
		_puddle_clock.stop()
	elif _puddle_clock.is_stopped():
		_puddle_clock.start()
	var level: float = water if snow_cover else 0.0
	if level < 0.05:
		if _puddles_on:
			_puddles_on = false
			_puddles.clear()
		return
	if not _puddles_on:
		_puddles_on = true
		_puddles.attach(_level)
	_puddles.depth = level


## How deep the snow is to the feet: its sound and prints (gs-audio 41; an older one stays as it was). Heard with
## cl_snow_cover off too; 0 clears the prints.
# hot-script: hook once per change of the air
func _snow_underfoot(depth: float) -> void:
	var presentation: Object = shaken.get(&"presentation") if shaken != null else null  # perf-lint: allow dynamic_call once per change of the air
	var steps: Object = presentation.get(&"steps") if presentation != null else null  # perf-lint: allow dynamic_call once per change of the air
	if steps != null and &"snow_depth" in steps:
		steps.set(&"snow_depth", depth)  # perf-lint: allow dynamic_call once per change of the air


## Rain drops on scope and red-dot glass (fc-weapons `set_rain`; an older pack has none and stays dry).
# hot-script: hook once per weather roll
func _wet_lenses(fall: Variant) -> void:
	var level := 0.0
	if "kind" in fall and fall["kind"] == "rain" and particles > 0.0:
		level = clampf(float(fall["density"]) / 2.5, 0.25, 1.0)
	const GLASS := "res://addons/fc_weapons/view/aw_optic_materials.gd"
	var glass: Script = load(GLASS) if ResourceLoader.exists(GLASS) else null
	if glass != null and glass.get_script_constant_map().has("RAIN_CODE"):
		glass.call(&"set_rain", level)  # perf-lint: allow dynamic_call once per weather roll, and an older pack has none


## Reads the roofs over the rain again: after a new sky, or when map collision arrived late. gs-fx spreads the work
## over physics ticks. Without its roof mask (before API 24) nothing happens.
func build_roofs() -> void:
	for fx in _weather.get_children():
		if &"roof_layers" in fx:
			fx.set(&"roof_layers", _make_roof_layers())  # perf-lint: allow dynamic_call once per roll or map; before gs-fx API 24 there is none


## The layers a roof is on: the world's, or the copy without the sky where an imported map has a sky box.
func _make_roof_layers() -> int:
	var world: Variant = game.map.collision_root if game != null and game.map != null else null
	if is_instance_valid(world):
		if _open_sky == null:
			_open_sky = AirSpace.new()
			_open_sky.name = "OpenSky"
			add_child(_open_sky)
		if _open_sky.prepare(world):
			return AirSpace.LAYER
	return GSPhysicsLayout.shooter_3d().mask_of([&"world"])  # perf-lint: allow alloc once per roll or map

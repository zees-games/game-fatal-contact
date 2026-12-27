extends Node3D
## What this machine draws and plays of the match's weather: rain and snow in the air, fog, lightning, snow on the
## ground, the wind, and the shake of a disaster.
##
## `fc_air.gd` says what the weather is and how old it is; this turns it into the gs_weather nodes. A client makes one
## at its first level and calls [method frame] once a drawn frame. The snow cover reads a map only when it snows.

const SnowCover := preload("fc_snow_cover.gd")

## cl_weather_particles: how much rain and snow falls, 0 (none) to 2.
static var particles := 1.0
## cl_snow_cover: whether snow is drawn on the ground.
static var snow_cover := true
## cl_wind_volume: how loud the wind is, 0 to 1.
static var wind_volume := 1.0
static var _live: WeakRef = null

const AirSpace := preload("fc_air_space.gd")

var game = null  # perf-lint: allow untyped_var the FcGame; typing it would preload the scripts that lead here
var allow_flashes := true
## The disaster shake at the camera, for the player's own camera offset. Zero without a disaster.
var shake := Vector3.ZERO

var _air: Node = null
var _level: Node3D = null
var _weather: GSWeather = null
var _snow: GSSnowCover = null
var _wind: GSWindSound = null
var _snow_on := false
var _wind_was := Vector3.INF
## The document on screen. A change of snow depth alone comes with the same one and must not start the rain anew.
var _drawn: Variant = null
var _t := 0.0
## A solid copy of an imported map without its sky box, which would keep the rain off the whole map.
var _open_sky: Node = null


# hot-script: console registration, once per console
static func bind_cvars(local: Object) -> void:
	local.call(&"add_var", &"cl_weather_particles", "How much rain and snow falls in the air, 0 (none) to 2 (twice as much).",
		func() -> Variant: return particles,
		func(v: Variant) -> Variant:
			particles = clampf(str(v).to_float(), 0.0, 2.0)
			_prefs_changed()
			return GSResult.success(particles))
	local.call(&"add_var", &"cl_snow_cover", "1 draws the snow that settles on the ground, 0 leaves the map bare.",
		func() -> Variant: return 1 if snow_cover else 0,
		func(v: Variant) -> Variant:
			snow_cover = str(v).to_int() != 0
			_prefs_changed()
			return GSResult.success(1 if snow_cover else 0))
	local.call(&"add_var", &"cl_wind_volume", "How loud the wind is, 0 (silent) to 1.",
		func() -> Variant: return wind_volume,
		func(v: Variant) -> Variant:
			wind_volume = clampf(str(v).to_float(), 0.0, 1.0)
			_prefs_changed()
			return GSResult.success(wind_volume))


# hot-script: when a setting changed
static func _prefs_changed() -> void:
	var view: Object = _live.get_ref() if _live != null else null
	if view != null:
		view.apply_prefs()


func _ready() -> void:
	_live = weakref(self)
	_weather = GSWeather.new()
	_weather.name = "Weather"
	_weather.fade_in = 2.0
	add_child(_weather)
	_snow = SnowCover.new()
	_snow.name = "SnowCover"
	add_child(_snow)
	_wind = GSWindSound.new()
	_wind.name = "Wind"
	if AudioServer.get_bus_index(&"SFX") >= 0:
		_wind.bus = &"SFX"
	add_child(_wind)
	apply_prefs()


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
	return [mesh]


## Draws the weather on [param level], new in the tree under its own sky. [param owner] is the client's game.
# hot-script: once per map
func show_on(owner: Node, level: Node3D) -> void:
	if game != owner:
		game = owner
		_air = null
		if not game.air_made.is_connected(_follow):
			game.air_made.connect(_follow)
	_level = level
	_snow_on = false
	_snow.clear()
	_drawn = null
	_roof_layers()  # The copy is made here, under the map hold, not at the first rain.
	_follow()


# hot-script: once per map
func _follow() -> void:
	if _air == null and game.air != null:
		_air = game.air
		_air.changed.connect(refresh)
	refresh()


# hot-script: when a setting changed
func apply_prefs() -> void:
	var cfg := GSWeatherConfig.new()
	cfg.density_scale = particles
	cfg.allow_flashes = allow_flashes
	_weather.apply_config(cfg)
	_wind.volume = wind_volume
	_drawn = null
	refresh()


## Everything again from the air: a new roll, a new sky or a setting.
# hot-script: once per roll, map or setting
func refresh() -> void:
	if _air == null or _level == null or not is_instance_valid(_level):
		return
	if _drawn == null or not is_same(_drawn, _air.doc):
		_drawn = _air.doc
		_weather.clear()
		if not _air.doc.is_empty():
			var applied := _weather.apply(_air.doc)
			if not applied.ok:
				GSLog.result(&"fc.air", "drawing the weather", applied)
			rebake_roofs()
	var depth: float = _air.snow_depth()
	var rate: float = _air.snow_rate()
	if not snow_cover or (depth <= 0.0 and rate <= 0.0):
		_snow_on = false
		_snow.clear()
		return
	if not _snow_on:
		_snow_on = true
		_snow.attach(_level)
	_snow.depth = depth
	_snow.set_rate(rate)


## Reads the roofs over the rain again: after a new sky, or when map collision arrived late. gs-fx spreads the work
## over physics ticks. Without its roof mask (before API 24) nothing happens.
# hot-script: once per roll or map
func rebake_roofs() -> void:
	for fx in _weather.get_children():
		if &"roof_layers" in fx:
			fx.set(&"roof_layers", _roof_layers())  # perf-lint: allow dynamic_call once per roll or map; before gs-fx API 24 there is none


## The layers a roof is on: the world's, or the copy without the sky where an imported map has a sky box.
# hot-script: once per roll or map
func _roof_layers() -> int:
	var world: Variant = game.map.collision_root if game != null and game.map != null else null
	if is_instance_valid(world):
		if _open_sky == null:
			_open_sky = AirSpace.new()
			_open_sky.name = "OpenSky"
			add_child(_open_sky)
		if _open_sky.prepare(world):
			return AirSpace.LAYER
	return GSPhysicsLayout.shooter_3d().mask_of([&"world"])  # perf-lint: allow alloc once per roll or map


## Once a drawn frame, with the camera at [param eye].
# hot-script: hands the frame to the addon and the wind's speed on when it moved
func frame(delta: float, eye: Vector3) -> void:
	if _air == null:
		return
	if _weather.doc != null:
		_weather.advance(delta, eye, _air.age())  # perf-lint: allow dynamic_call one a frame
	if _air.wind != _wind_was:
		_wind_was = _air.wind
		_wind.set_speed(_wind_was.length())
	if _air.disasters != null:
		_shake(delta, eye)


## The same two sines an axis as the addon's GSDisasterShake, which writes a Camera3D this game's player owns.
# hot-script: one camera, only while a disaster runs; belongs in gs-sim with the disaster step
func _shake(delta: float, eye: Vector3) -> void:
	_t += delta
	var amount: float = _air.disasters.manager.shake_at(eye)  # perf-lint: allow dynamic_call one a frame, during a disaster
	if amount <= 0.0:
		shake = Vector3.ZERO
		return
	var k := amount * amount * GSDisasterShake.MAX_OFFSET
	shake = Vector3(k * (sin(_t * 43.0) * 0.6 + sin(_t * 71.3) * 0.4), k * (sin(_t * 37.7 + 1.3) * 0.6 + sin(_t * 59.1) * 0.4), 0.0)

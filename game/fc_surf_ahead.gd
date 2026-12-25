extends RefCounted
## What a ride edge's simulator asks of the map each tick (its volumes, and where the ride ends) as plain values, so
## gs-sim can run the bot's look-ahead without the two callables. `FcSurf` still sets those: they are the script path,
## and the only one for a course or map volumes of another script than the ones read here.

const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
## How far off a landing's height still stands on it, metres (`EdgeCourse.event_at`).
const LANDING_REACH := 0.6


## Hands [param sim] the course (its fall height, landing speed, teleports and landing islands) and [param mechanics]
## (null: a map without volumes). False when the simulator cannot take them.
# hot-script: runs once per ride's simulator, never in a tick
static func tell(sim: GSFpsSimulator, mechanics: FcMapMechanics, nav: GSBotNav, islands: PackedInt32Array,
		pits: Array[AABB], floor_y: float, land_fall: float) -> bool:
	if not sim.has_method(&"set_ahead"):  # perf-lint: allow dynamic_call once per simulator
		return false
	if mechanics != null and mechanics.get_script() != FcMapMechanics:
		return false
	var boxes := PackedFloat64Array()
	for box in pits:
		_box(boxes, box)
	var ends := PackedFloat64Array([floor_y, land_fall, LANDING_REACH, GSBotNavGeometry.ISLAND_CELL])  # perf-lint: allow alloc once per simulator
	var course: Array[PackedFloat64Array] = [ends, boxes, _triangles(nav, islands)]  # perf-lint: allow alloc once per simulator
	# By name: an older addon has no such method.
	return bool(sim.call(&"set_ahead", places(mechanics, sim.motor.tunables.gravity), course))  # perf-lint: allow dynamic_call once per simulator


## The rules, pushes, gravity volumes and conveyors of [param mechanics] as gs-sim's `set_ahead` and `set_places` take them.
# hot-script: runs once per ride's simulator or per map, never in a tick
static func places(mechanics: FcMapMechanics, gravity: float) -> Array[PackedFloat64Array]:
	var pushes := PackedFloat64Array()
	var gravities := PackedFloat64Array()
	var conveyors := PackedFloat64Array()
	if mechanics != null:
		for p in mechanics.pushes:
			_box(pushes, p["box"])
			_vector(pushes, p["push"])
			pushes.append(1.0 if p["once"] else 0.0)
		for g in mechanics.gravity:
			_box(gravities, g["box"])
			gravities.append(float(g["scale"]))
		for c in mechanics.conveyors:
			_box(conveyors, c["box"])
			_vector(conveyors, c["push"])
	var rules: PackedFloat64Array = [FcMapMechanics.TOUCH_BELOW, FcMapMechanics.STAND_TOLERANCE,  # perf-lint: allow alloc once per simulator
		gravity, 0.0, -INF, 0.0, 0.0]
	return [rules, pushes, gravities, conveyors]  # perf-lint: allow alloc once per simulator


## The landing islands' triangles by grid cell, the buckets `GSBotNav.on_island` reads (built here if it has not yet).
# hot-script: runs once per ride's simulator, never in a tick
static func _triangles(nav: GSBotNav, islands: PackedInt32Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var all := nav.islands()
	for index in islands:
		if index < 0 or index >= all.size():
			continue
		var island: Dictionary = all[index]  # perf-lint: allow untyped_array the nav's own table
		if not island.has("grid"):
			island["grid"] = GSBotNavGeometry.grid(nav.mesh, island)
		var grid: Dictionary = island["grid"]  # perf-lint: allow untyped_array the nav's own table
		for cell: Vector2i in grid:
			for tri: Array in grid[cell]:  # perf-lint: allow untyped_array the nav grid's own rows
				out.append(cell.x)
				out.append(cell.y)
				for k in 3:
					_vector(out, tri[k])
	return out


# hot-script: runs once per ride's simulator, never in a tick
static func _box(out: PackedFloat64Array, box: AABB) -> void:
	_vector(out, box.position)
	_vector(out, box.size)


# hot-script: runs once per ride's simulator, never in a tick
static func _vector(out: PackedFloat64Array, v: Vector3) -> void:
	out.append(v.x)
	out.append(v.y)
	out.append(v.z)

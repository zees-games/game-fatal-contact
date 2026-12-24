extends "fc_surf_pilot.gd"

## Bots ride the ramps of a combat surf map: ride edges between the platforms in the bots'
## routes, and the surf pilot on the legs while a bot rides one.
##
## [b]Why a combat surf map needs this.[/b] [GSBotNav] bakes what a body can stand on, and a
## ramp steeper than the slope limit is never ground, so an imported surf map bakes as islands:
## the spawn platforms, the landings at the foot of each ramp, the jail. A bot's route to another
## platform ended at the edge of its own and it walked straight off. A ride edge is a navigation
## link from one platform to another that the map's ramps carry a player across; a route may
## cross it, and when the brain reaches its start ([member GSBotIntent.ride]) the legs are
## gs-bot's [GSBotSurfPilot]'s until it lands, while the brain keeps aiming and shooting.
##
## [b]Learned offline, from the map alone.[/b] `tools/surf_rides.tscn` finds the edges (a search
## from each platform for a ride that lands on another), and plans each on the real motor with
## gs-bot's [GSBotSurfPlanner]: rides from perturbed starts, then repair rounds from wherever
## the pilot fails. The result is `maps/surf/<id>.surf.json`; nothing is planned at map load.
## The map's teleports are pits on every ride, and walkable links in the routes (a bot at the
## foot of a ramp walks into the teleport that takes it back up). Reasoning and numbers:
## docs/imported-maps.md, "Bots ride the ramps".
##
## [b]Loaded by path, and only on a shell that has it.[/b] This file names gs-bot's level 4 and
## gs-player-controller's level 3 ([GSBotSurfRide], [GSFpsSimulator]); `fc_bots.gd` loads
## it only when both are there, so an older shell's bots walk as they did.

const CHANNEL := "arena.surf"

const FcPaths := preload("fc_paths.gd")
const FcBotsWorld := preload("fc_bots_world.gd")
const FcPlayer := preload("fc_player.gd")
const FcRideSource := preload("fc_ride_source.gd")
const FcSurfAhead := preload("fc_surf_ahead.gd")
const FcMap := preload("../maps/fc_map.gd")

## Where a map's rides are kept.
const CACHE := "res://maps/surf/%s.surf.json"

## Metres per unit in the cache file: the genre unit, as game-airdrift's caches.
const UNITS := 0.01905

## Ride ids are edge indices; a teleport link's id is this plus the pit's index.
const TELEPORT_BASE := 1000
## A ride edge's route cost per metre: a ride covers its ground several times faster than walking,
## and at a walked metre's cost a drop off a pad's rim (gs-bot's drop links) outbid the ride from it.
const RIDE_COST := 0.25

## The longest a ride may run before the bot is told it did not land, seconds.
const RIDE_SECONDS := 30.0
## How near a teleport's landing a ride's start is for the ride to be that pad's (see [method pad_ride_at]).
const PAD_REACH := 3.0

## How far below the map's bounds a ride has fallen out (what `FcPlayer` catches).
const FALL_OUT_DEPTH := 10.0


## A ride's course on a combat surf map: arriving is standing on the landing platform; a pit is
## any of the map's teleports, and falling out under the map.
class EdgeCourse:
	extends GSBotSurfCourse

	var nav: GSBotNav = null
	var landing_island: int = -1
	## The landing island and its neighbours at its height: a floor a kerb splits is two islands
	## to the mesh and one floor to a rider (surf_ski_2's bottom).
	var landing_islands: PackedInt32Array = PackedInt32Array()
	var pit_boxes: Array[AABB] = []

	func event_at(state: Variant) -> int:
		var p: Vector3 = state.position
		if p.y < floor_y:
			return EVENT_BELOW
		# Before the goal: a teleport on the landing platform still takes the player away.
		for box in pit_boxes:
			if box.has_point(p):
				return EVENT_PIT
		# Standing, or nearly: the mesh is baked at 46 degrees and these maps' movement stands at
		# 45.57, so a landing's edge can be a slope the motor slides on and the mesh walks on.
		var v: Vector3 = state.velocity
		if state.is_grounded() or v.y > -LANDED_FALL:
			for island in landing_islands:
				if nav.on_island(island, p, 0.6):
					return EVENT_GOAL
		return EVENT_NONE


## One ride edge: from where, to where, its course, its cache and its simulator.
class Edge:
	extends RefCounted
	var id: int = 0
	var from: Vector3 = Vector3.ZERO
	var to: Vector3 = Vector3.ZERO
	var course: EdgeCourse = null
	var cache: GSBotSurfPilot = null
	## Built from the first bot that rides it, with the course as its oracle.
	var sim: GSFpsSimulator = null
	var veto: bool = true
	## Whether it is in the mesh: planned, and landing on an island of this bake.
	var linked: bool = false


var map: FcMap = null
var nav: GSBotNav = null
var edges: Array[Edge] = []
## Recorded rides ([code]fc_surf_rides.gd[/code]): an edge with a verified recording rides one of them.
var rides: FcRideSource = null
## The empty pick when the map has no recorded rides, shared rather than built each takeoff.
const _NO_RECORDING: Dictionary = {}

## Teleport link id -> [from, to].
var teleports: Dictionary = {}
## Teleport id -> the linked edge that starts on its landing pad, built with the teleports' links.
var _pads: Dictionary[int, int] = {}

## Rides begun and how they ended, and the microseconds spent steering them, for describe().
var begun: int = 0
var landed: int = 0
var fell: int = 0
var timed_out: int = 0
var steer_usec: int = 0
var steer_ticks: int = 0
## The pilots' own counts (GSBotSurfPilot.describe: simulated look-ahead and veto ticks, checks, vetoes, resyncs) summed over ended rides, and how many rode a recording instead.
var pilot_totals: Dictionary = {}


## The cache path for a map id.
static func path_for(id: StringName) -> String:
	return FcPaths.rebase(CACHE) % String(id)


## The rides of [param p_map] on [param p_nav] (baked and ready), linked into it, or null when
## the map has no cache.
static func load_for(p_map: FcMap, p_nav: GSBotNav) -> RefCounted:
	var path := path_for(p_map.id)
	if not FileAccess.file_exists(path):
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		GSLog.warn(CHANNEL, "a surf cache that does not read", {"path": path})
		return null
	var made: RefCounted = (load(FcPaths.rebase("res://game/fc_surf.gd")) as GDScript).new()
	made.call(&"attach", p_map, p_nav, parsed)
	return made


## A short hash of [param p_nav]'s mesh (vertices to 5 cm, polygons), so a cache can tell which bake it was planned on.
static func bake_id(p_nav: GSBotNav) -> String:
	var mesh := p_nav.mesh
	if mesh == null:
		return ""
	var bytes := PackedInt32Array()
	for v in mesh.get_vertices():
		bytes.append(roundi(v.x * 20.0))
		bytes.append(roundi(v.y * 20.0))
		bytes.append(roundi(v.z * 20.0))
	for i in range(mesh.get_polygon_count()):
		bytes.append_array(mesh.get_polygon(i))
		bytes.append(-1)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(bytes.to_byte_array())
	return ctx.finish().hex_encode().substr(0, 12)


## Builds the edges from [param data] and links them, and the map's teleports, into the mesh.
func attach(p_map: FcMap, p_nav: GSBotNav, data: Dictionary) -> void:
	map = p_map
	nav = p_nav
	var units := float(data.get("units", UNITS))
	var recorded := str(data.get("bake", ""))
	if recorded != "" and recorded != bake_id(nav):
		# Edges were planned on other polygons: their landings no longer match this mesh.
		GSLog.warn(CHANNEL, "a surf cache planned on another nav bake, rides skipped; replan with tools/surf_rides_all.py --replan",
			{"map": String(map.id), "cached": recorded, "bake": bake_id(nav)})
		_link_teleports()
		return
	nav.begin_batch()
	for row: Dictionary in data.get("edges", []):
		var from := _vector(row.get("from", []), units)
		var to := _vector(row.get("to", []), units)
		var edge := Edge.new()
		edge.id = edges.size()
		edge.from = from
		edge.to = to
		edge.veto = bool(row.get("veto", true))
		edge.course = course_for(map, nav, from, to, float(row.get("reference_yaw", NAN)))
		edge.cache = GSBotSurfPilot.new()
		edge.cache.load_stage(row, units)
		edges.append(edge)
		if edge.cache.size() == 0:
			# Found and not planned yet: not ridden, and not routed over.
			continue
		if edge.course.landing_island < 0:
			GSLog.warn(CHANNEL, "a ride edge that lands nowhere on this mesh", {"map": String(map.id), "edge": edge.id})
			continue
		nav.add_ride(from, to, edge.id, RIDE_COST)
		edge.linked = true
	nav.end_batch()
	_link_teleports()
	GSLog.info(CHANNEL, "ride edges linked", {"map": String(map.id), "edges": edges.size(), "teleports": teleports.size()})


## The course of a ride from [param from] to the platform under [param to] on [param p_map]:
## the tool plans on it and the game rides on it, so both are this one function.
static func course_for(p_map: FcMap, p_nav: GSBotNav, from: Vector3, to: Vector3, yaw: float = NAN) -> EdgeCourse:
	var course := EdgeCourse.new()
	course.nav = p_nav
	course.start = from
	course.goal_centre = to
	course.landing_island = landing_island_at(p_nav, to)
	course.landing_islands = landing_floor(p_nav, course.landing_island)
	course.gravity = 800.0 * UNITS
	var bounds: AABB = p_map.bounds
	course.floor_y = bounds.position.y - FALL_OUT_DEPTH
	for pit: Dictionary in p_map.pits:
		course.pit_boxes.append(pit["box"])
	course.unsupported_fn = unsupported_test(p_map)
	course.toward_goal = true
	course.unsupported_penalty = UNSUPPORTED_PENALTY
	var _settled := course.settle()
	course.start_yaw = course.reference_yaw() if is_nan(yaw) else yaw
	return course


## The island under [param to], or the one at the nearest mesh point within [constant LANDING_SNAP]: a bake with a bigger hull leaves a cached landing a hand's breadth outside the platform.
static func landing_island_at(p_nav: GSBotNav, to: Vector3) -> int:
	var island := p_nav.island_at(to, 1.0)
	if island >= 0:
		return island
	var snapped := p_nav.closest(to)
	return p_nav.island_at(snapped, 1.0) if snapped.distance_to(to) <= LANDING_SNAP else -1


## [param island] and every island whose outline comes within [constant FLOOR_JOIN] metres of
## its and whose height is within [constant FLOOR_STEP]: one floor, however the bake split it.
static func landing_floor(p_nav: GSBotNav, island: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if island < 0:
		return out
	out.append(island)
	var all := p_nav.islands()
	var box: AABB = all[island]["bounds"]
	# FLOOR_JOIN across and FLOOR_STEP up or down: grown by FLOOR_JOIN all round, a flat island never met one
	# 2 m below it, and ski_2's bottom stayed two floors (rim 9 and pit 3) to the recorder and the course.
	var reach := Vector3(FLOOR_JOIN, FLOOR_STEP, FLOOR_JOIN)
	var near := AABB(box.position - reach, box.size + reach * 2.0)
	for other: Dictionary in all:
		var i: int = other["index"]
		var obox: AABB = other["bounds"]
		if i != island and near.intersects(obox.grow(0.01)) and absf(obox.get_center().y - box.get_center().y) <= FLOOR_STEP:
			out.append(i)
	return out


## Falling slower than this, m/s, on the landing island is landed.
const LANDED_FALL := 3.0

const FLOOR_JOIN := 1.5

## How far a cached landing may sit off the mesh and still count as on its nearest island, metres.
const LANDING_SNAP := 0.5
const FLOOR_STEP := 3.0


## `func(state) -> bool`: nothing but the map's floor under the state within a long fall. What
## keeps the planner's beam on the ramps (see [member GSBotSurfCourse.unsupported_fn]).
static func unsupported_test(p_map: FcMap) -> Callable:
	var root: Node3D = p_map.collision_root
	var bounds: AABB = p_map.bounds
	var floor := bounds.position.y + SUPPORT_ABOVE_FLOOR
	return func(state: Variant) -> bool:
		if root == null or not root.is_inside_tree():
			return false
		var p: Vector3 = state.position + Vector3.UP * 0.2
		var v: Vector3 = state.velocity
		var space := root.get_world_3d().direct_space_state
		# Straight down, and down along where it is going: a jump across the gap to a ramp's top
		# has only the floor straight under it, and the ramp ahead.
		var flat := Vector3(v.x, 0.0, v.z)
		var rays: Array[Vector3] = [Vector3.DOWN]
		if flat.length() > 1.0:
			flat = flat.normalized()
			for ahead in [1.0, 2.0, 4.0]:
				rays.append((flat * ahead + Vector3.DOWN).normalized())
		for direction in rays:
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p, p + direction * SUPPORT_REACH))
			if not hit.is_empty() and (hit["position"] as Vector3).y >= floor:
				return false
		return true


## What an unheld state scores less, metres: more than a fall's worth of speed buys, so a line
## that has left the ramps never outranks one still on them.
const UNSUPPORTED_PENALTY := 150.0

## A state is held when something stands under it within this far, metres, and higher than this
## over the map's floor (the floor of a combat surf map is a teleport back to the top).
const SUPPORT_REACH := 60.0
const SUPPORT_ABOVE_FLOOR := 8.0


## Each teleport whose box stands on a platform and whose destination is on one is a walked link:
## a bot at the foot of a ramp walks into it and comes out at the top.
func _link_teleports() -> void:
	var pits: Array[Dictionary] = map.pits
	nav.begin_batch()
	for i in range(pits.size()):
		var box: AABB = pits[i]["box"]
		var dest: Vector3 = pits[i]["to"]
		if box.size.x > 12.0 or box.size.z > 12.0:
			# A floor under half the map is where a fall ends, not a door anybody walks to.
			continue
		var floor_point := Vector3(box.get_center().x, box.position.y, box.get_center().z)
		var near := nav.closest(floor_point)
		if Vector2(near.x - floor_point.x, near.z - floor_point.z).length() > 1.0 or absf(near.y - floor_point.y) > 1.5:
			continue
		var landing := nav.closest(dest)
		if landing.distance_to(dest) > 2.5:
			continue
		var id := TELEPORT_BASE + i
		teleports[id] = [near, landing]
		# Nearly free: the distance a teleport covers is not walked.
		nav.add_ride(near, landing, id, 0.01)
	nav.end_batch()
	_build_teleport_pads()


## A route that may ride or teleport (see [method GSBotNav.route]).
func route_detail(from: Vector3, to: Vector3) -> Dictionary:
	return nav.route(from, to)


## The landing platforms, as places worth roaming to: without them every waypoint is a spawn,
## and on these maps the spawns are one platform pair at the top.
func landing_points() -> PackedVector3Array:
	var out := PackedVector3Array()
	for edge in edges:
		if edge.linked:
			out.append(edge.to)
	# The way up to a ride that starts away from the spawns is a place to roam to: the teleport's door, since nothing else sends a
	# bot there. The pad itself is no goal: a route to it ends on the floor beneath, never through the teleport's link.
	for id: int in _pads:
		out.append((teleports[id] as Array)[0])
	return out


## Teleport id -> the linked edge that starts on its landing pad, away from the spawn islands.
func _build_teleport_pads() -> void:
	_pads.clear()
	var spawn_islands := PackedInt32Array()
	for spawn: Transform3D in map.spawns:
		# A spawn off the mesh is no island: kept as -1 it matched every pad off the mesh too.
		var island := nav.island_at(spawn.origin, 2.0)
		if island >= 0:
			spawn_islands.append(island)
	for id: int in teleports:
		var pad: Vector3 = (teleports[id] as Array)[1]
		for edge in edges:
			if edge.linked and edge.from.distance_to(pad) < PAD_REACH and not spawn_islands.has(nav.island_at(edge.from, 2.5)):
				_pads[id] = edge.id
				break


## The ride starting on the teleport pad at [param at], or -1. A pad's push throws a player down the ramp before a walked route
## reaches the ride's corner, so the ride is the only way off the pad and a bot a teleport put there takes it.
func pad_ride_at(at: Vector3) -> int:
	for id: int in _pads:
		if edges[_pads[id]].from.distance_to(at) < PAD_REACH:
			return _pads[id]
	return -1


## A teleport door is a pit about a metre wide. The brain passes a route's door corner at 1 m and then heads for the landing
## across the map, past the pit, and a free roamer whose waypoint is the door counts it reached at 2 m. When the bot gets
## to a door either way, walk to its centre until the teleport takes it (a second).
func _walk_into_door(mind: FcBotsWorld.Mind, intent: GSBotIntent, state: GSFpsState, tick: int, tick_rate: float) -> void:
	if state == null:
		return
	if intent.ride >= TELEPORT_BASE and teleports.has(intent.ride):
		mind.door = (teleports[intent.ride] as Array)[0]
		mind.door_until = tick + int(tick_rate)
	elif mind.door == Vector3.INF and mind.brain != null and not intent.fire and intent.state == &"roam":
		var target: Vector3 = mind.brain.roam_target()
		for id in teleports:
			var near: Vector3 = (teleports[id] as Array)[0]
			if target != Vector3.INF and Vector2(target.x - near.x, target.z - near.z).length() < 0.2 and absf(target.y - near.y) < 1.0 \
					and Vector2(near.x - state.position.x, near.z - state.position.z).length() < 3.0:
				mind.door = near
				mind.door_until = tick + int(tick_rate)
				break
	if mind.door == Vector3.INF:
		return
	var flat := Vector2(mind.door.x - state.position.x, mind.door.z - state.position.z)
	if mind.teleported or tick >= mind.door_until or flat.length() < 0.15 or absf(mind.door.y - state.position.y) > 2.0:
		mind.door = Vector3.INF
		return
	var yaw := deg_to_rad(intent.yaw)
	var dir := flat.normalized()
	intent.move = Vector2(dir.dot(Vector2(cos(yaw), -sin(yaw))), dir.dot(Vector2(-sin(yaw), -cos(yaw)))).limit_length(1.0)


## The legs of [param bot] this tick, when its route reached a ride edge or it is riding one:
## [param intent] (the brain's) gets the pilot's move and jump for its own view.
func steer(p_bot: Object, p_mind: RefCounted, intent: GSBotIntent, tick: int, tick_rate: float) -> void:
	var bot := p_bot as FcPlayer
	var mind := p_mind as FcBotsWorld.Mind
	var ride: GSBotSurfRide = mind.ride
	var controller: GSFpsController = bot.controller
	var state: GSFpsState = controller.state if controller != null else null
	var alive := state != null and bot.is_alive()
	if ride == null:
		_walk_into_door(mind, intent, state, tick, tick_rate)
		var id := intent.ride
		if id < 0 and mind.teleported:
			id = pad_ride_at(state.position if state != null else Vector3.INF)
		if id < 0 or id >= edges.size() or not edges[id].linked or not alive:
			return
		var edge := edges[id]
		var sim := _sim_for(edge, controller) if edge.veto else null
		ride = GSBotSurfRide.new().begin(edge.cache, edge.course, sim, tick, tick_rate, RIDE_SECONDS)
		# A recording starts at the takeoff fc_surf_rides.gd saw (airborne above no island), so the pilot runs up and the recording takes over there.
		var recorded: Dictionary = rides.pick(edge.id) if rides != null else _NO_RECORDING
		if not recorded.is_empty():
			ride.set_meta(&"recording", recorded)
		mind.ride = ride
		begun += 1
	if ride != null and ride.has_meta(&"recording") and state != null and not state.is_grounded() and nav.island_at(state.position, 1.0) < 0:
		var entry: Dictionary = ride.get_meta(&"recording")
		ride.remove_meta(&"recording")
		ride.picked = entry
		ride.recorded = entry["data"]
		ride.decode = rides.decode
		ride.ticks = 1
	var status := GSBotSurfRide.FELL
	if alive:
		var began := Time.get_ticks_usec()
		status = ride.steer(state, intent, tick)
		var spent := Time.get_ticks_usec() - began
		steer_usec += spent
		if GSFrameCost.enabled:
			GSFrameCost.add_usec(&"surf_pilot", spent, "bot steer, ride %d" % intent.ride)  # perf-lint: allow string_build only while the frame-cost profile is on
		steer_ticks += 1
	if status == GSBotSurfRide.RIDING:
		return
	match status:
		GSBotSurfRide.LANDED:
			landed += 1
		GSBotSurfRide.TIMED_OUT:
			timed_out += 1
		_:
			fell += 1
	_tally(ride)
	mind.ride = null
	if mind.brain != null:
		mind.brain.ride_ended(status == GSBotSurfRide.LANDED)


## The simulator a ride's veto runs on: the riding player's own motor over the map's brushes
## (never its solid-players wrapper: the others' hulls would stand still in a forecast), the
## map's pushes as its mechanics, the edge's course as its oracle.
func _sim_for(edge: Edge, controller: GSFpsController) -> GSFpsSimulator:
	# Rebuilt when the rider steps at another rate than the one it was built for: a forecast
	# stepped at a stale rate vetoes rides that would land and passes ones that fall.
	if edge.sim != null and is_equal_approx(edge.sim.delta, 1.0 / float(maxi(controller.tick_rate, 1))):
		return edge.sim
	var body: GSFpsBody = map.movement_body()
	if body == null:
		return null
	controller.body.copy_filters_to(body)
	var sim := controller.simulator(body)
	if sim == null:
		return null
	sim.oracle = edge.course.event_at
	var mechanics := map.mechanics
	if mechanics != null:
		sim.mechanics = func(state: GSFpsState, motor: GSFpsMotor, delta: float, start: Vector3) -> int:
			mechanics.simulate(motor, state, start, delta)
			return GSFpsSimulator.EVENT_NONE
	var course := edge.course
	if course.get_script() == EdgeCourse:
		FcSurfAhead.tell(sim, mechanics, course.nav, course.landing_islands, course.pit_boxes, course.floor_y, LANDED_FALL)
	edge.sim = sim
	return sim


static func _vector(row: Array, units: float) -> Vector3:
	return Vector3(float(row[0]), float(row[1]), float(row[2])) * units if row.size() >= 3 else Vector3.ZERO


func describe() -> Dictionary:
	return {"edges": edges.size(), "linked": edges.filter(func(e: Edge) -> bool: return e.linked).size(),
		"teleports": teleports.size(), "begun": begun, "landed": landed,
		"fell": fell, "timed_out": timed_out,
		"steer_us_per_tick": snappedf(float(steer_usec) / maxf(1.0, float(steer_ticks)), 0.1),
		"steer_ticks": steer_ticks, "pilot": pilot_totals}


func _tally(ride: GSBotSurfRide) -> void:
	if not ride.recorded.is_empty():
		pilot_totals["recorded"] = int(pilot_totals.get("recorded", 0)) + 1
		return
	if ride.pilot == null:
		return
	var d := ride.pilot.describe()
	for key: String in ["checks", "vetoes", "hopeless", "resyncs", "lookahead_ticks", "veto_ticks"]:
		pilot_totals[key] = int(pilot_totals.get(key, 0)) + int(d.get(key, 0))

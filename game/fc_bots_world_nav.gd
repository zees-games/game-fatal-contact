extends RefCounted

const CHANNEL := "arena.bots"
## A drop up to this many metres gets a reverse climb edge on a team map, and the ids those take.
const LEDGE_CLIMB_MAX := 2.2
const LEDGE_CLIMB_ID := 5000000
## Maps that bake at a finer voxel than gs-bot's default 0.175 m, by map id. cp-orange-x3's ramp up to point 3 is 1.1 m wide with a 0.81 m body: at
## 0.175 the eroded strip lands on the ramp's edge and the bots catch its corner and never climb it. The result is sensitive to the cell (0.1 and 0.08
## stall them there, 0.125 climbs it): keep headless_control_point green when changing it.
const NAV_CELL_DEFAULT := 0.175
const NAV_CELL_BY_MAP := {&"cp-orange-x3": 0.125}
## Maps whose bake erodes by less than the body's radius, by map id.
const NAV_RADIUS_BY_MAP := {&"cp-orange-x3": 0.3}
## [code]fc_surf.gd[/code]'s CACHE: that script loads by path only (gs-bot 4), so it is not preloaded here.
const SURF_CACHE := "res://maps/surf/%s.surf.json"
## Damage a second from which a map's hurt volume is ground no bot routes over: a full-health body lasts two seconds.
const HURT_AVOID := 50.0
## The same for a hurt volume that spares a side (a base's own field): any real damage, for only the side it hurts goes round.
const HURT_GUARD := 1.0
## GSBotLinks.joined's ladder count and a GSBotLinks.ladders entry's box.
const JOINED_LADDERS := "ladders"
const LADDER_BOX := "box"

const FcPaths := preload("fc_paths.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcHostStages := preload("fc_host_stages.gd")
const FcBotGlass := preload("fc_bot_glass.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcSurfPilot := preload("fc_surf_pilot.gd")


class NavWorld:
	extends GSBotWorld

	var game: Object = null
	var brains: Dictionary[int, GSBotBrain] = {}
	## The live contacts filed by cell of [member FcBots.think_near] metres (key -> contacts), for [method FcBots._nobody_near]; empty cell size: not built.
	var near_cells: Dictionary = {}
	var near_cell: float = 0.0
	## The cell arrays [member near_cells] is filed into, kept across ticks; the first [member _cells_used] are this tick's.
	var _cell_pool: Array[Array] = []
	var _cells_used: int = 0
	## [member FcBots.think_near], set by the thinking bot before [method refresh].
	var near_reach: float = 0.0
	var _tick: int = -1
	## The drop list of [member _drops_tick]: drops lie still while the brains of a tick think, and every brain asks.
	var _drops_held: Array = []
	var _drops_tick: int = -1
	## The graph bots walk on and the map it was built for: the horde's when it has one,
	## built here on a built-in map when it does not, none on an imported map.
	var _graph: GSNpcNavGraph = null
	var _graph_map: Object = null
	## An imported map's walkable mesh, baked from its brushes in the background, and the map
	## it is for. See [method _nav_for_map].
	var _nav: GSBotNav = null
	var _nav_map: Object = null
	## The map's nav source holder ([code]FcMapImported.nav_source[/code]) while [member _nav]
	## parses it: the parse is sliced over frames, so it is freed once the bake reports back.
	var _nav_source: Object = null
	## The map's ride edges ([code]fc_surf.gd[/code]), once its mesh has landed and if it has
	## a surf cache; and whether that was looked for on this mesh.
	var _surf: FcSurfPilot = null
	var _surf_looked: bool = false
	## Whether a side of this map's mesh keeps off ground of its own ([method _setup_nav_guards]).
	var _guarded: bool = false
	var _surf_tick: int = -1
	var _surf_now: FcSurfPilot = null
	## The map's ladders joined into [member _nav] as climb edges, and how many got one.
	var _ladders: GSBotLinks = null
	## The drop and hop edges found on the mesh (kept so they are not collected).
	var _edges: GSBotLinks = null
	## False in a test that wants ladders to be the only way up.
	var join_edges := true
	## The drop, hop and stitch search under way (gs-bot 26), a slice a frame: the map change's longest bot work.
	var _joining := false
	var _join_frame := -1
	## Microseconds of edge and ladder join a frame (0 = the whole join in one call). A slice ends on the wall clock, so
	## where the join paused varies on a loaded box, and the match played after it can differ (a ground normal);
	## a suite that compares two matches on an imported map sets 0 (headless_botthreads).
	static var join_slice_usec := 6000
	## The link pass after the edge search, a stage a frame: 0 while the search runs, then ledge climbs, roam points, ladders.
	## The last join slice and the whole pass together were one 40 ms server tick, and the pass alone 21 ms.
	var _link_stage := 0
	## A link stage still under way across frames: the ledge climbs' map update landing on the navigation server's
	## threads, or the ladders joined a slice a frame (gs-bot's GSBotNav.release(true)/settled()). The nav answers
	## unready meanwhile, so this, not is_ready, keeps the pass stepping.
	var _link_busy := false
	## The ladders being joined by [method _link_ladders_sliced], null before and after.
	var _ladder_join: GSBotLinks = null
	## The nav's gs-bot has GSBotNav.release(true)/settled() (no API level of its own), asked once per nav by [method _setup_nav_release].
	var _nav_releases := false
	## Whether a route may be put off: gs-bot 82 counts the searches, and a gs-sim mind older than GSSimNavRoute would
	## take the put-off answer for no way at all.
	static var _budgets: bool = GSAddonApi.build_level("gs_bot") >= 82 \
			and (ClassDB.class_exists(&"GSSimNavRoute") or not ClassDB.class_exists(&"GSSimBotMind"))
	## Parallel think (cvar `bot_threads`, FcBotThreads): while true, brains on worker threads ask this world, whose
	## sight and wall rays then use queries of their own on [member _par_space] and whose other answers take [member _par_lock].
	var par: bool = false
	var _par_space: PhysicsDirectSpaceState3D = null
	var _par_trace: GSTrace = null
	var _par_physics: bool = false
	var _par_lock := Mutex.new()
	## GodotPhysics3D answers every query out of buffers the space shares, so rays go one at a time.
	var _ray_lock := Mutex.new()
	## The ray query of [method _ray_par], made once and only touched under [member _ray_lock].
	var _par_query := _make_par_query()
	## The trace's sight glass, looked up once by [method par_begin] (see [method _glass_of_trace]).
	var _par_trace_glass: GSMapGlassSight = null
	## Any player's arsenal, taken on the main thread (walking the roster is not for a worker).
	var _par_arsenal: Array = [null]
	## Player id -> the held projectile weapon's ballistics (null for none), written by par_begin on the main thread
	## ([method _proj_prepare]), read lock-free by workers; the speed is read live from it.
	var _par_proj_tuning: Dictionary = {}
	## Whether each [GSWeaponDef]'s behaviour is the projectile one ([method _projectile_speed_of]); its speed is read live.
	var _projectile_def: Dictionary[GSWeaponDef, bool] = {}
	## For each gun whose bullets fly: a ballistics of its own whose `speed` is how fast a round flies now, 0 while guns hit at once.
	var _leads: Dictionary[GSWeaponDef, GSWeaponBallistics] = {}
	## The trace's ray observer (dropped weapons nudged by a shot) is called on the main thread: a worker's wall
	## rays are logged per job and replayed in job order by [method par_end].
	var _par_observe: bool = false
	var _par_job: Dictionary = {}
	var _par_rays: Dictionary = {}

	static func _make_par_query() -> PhysicsRayQueryParameters3D:
		var q := PhysicsRayQueryParameters3D.new()
		q.collide_with_areas = false
		q.collide_with_bodies = true
		q.hit_from_inside = false
		return q

	## Files [param first] into a new cell [param k] of [member near_cells], reusing a kept cell array.
	func make_near_cell(k: int, first: Variant) -> void:
		if _cells_used == _cell_pool.size():
			_cell_pool.append([])
		var made := _cell_pool[_cells_used]
		_cells_used += 1
		made.clear()
		made.append(first)
		near_cells[k] = made

	static func near_key(x: float, z: float, cell: float) -> int:
		return (int(floorf(x / cell)) + 4096) * 8192 + int(floorf(z / cell)) + 4096

	## Files the live [param contacts] into [member near_cells]; built only with [param grid] on and above 16 contacts. With this
	## tick's [GSBotContactTable], the cells hold its rows (ints), read from its columns.
	func _near_refresh(contacts: Array, grid: bool) -> void:
		near_cells.clear()
		_cells_used = 0
		near_cell = 0.0
		var t := table()
		if t != null and grid and near_reach > 0.0 and t.size() > 16:
			near_cell = near_reach
			for i in t.size():
				if t.flags[i] & GSBotContactTable.ALIVE != 0:
					var at := t.positions[i]
					var k := near_key(at.x, at.z, near_cell)
					var cell: Variant = near_cells.get(k)
					if cell == null:
						make_near_cell(k, i)
					else:
						(cell as Array).append(i)
		elif t == null and grid and near_reach > 0.0 and contacts.size() > 16:
			near_cell = near_reach
			for c: GSBotContact in contacts:
				if c.alive:
					var k := near_key(c.position.x, c.position.z, near_cell)
					var cell: Variant = near_cells.get(k)
					if cell == null:
						make_near_cell(k, c)
					else:
						(cell as Array).append(c)

	func par_end() -> void:
		par = false
		if _par_observe:
			var jobs := _par_rays.keys()
			jobs.sort()
			for job: int in jobs:
				for r: Array in _par_rays[job]:
					_par_trace.ray_observer.call(r[0], r[1], r[2])
		_par_rays.clear()
		_par_arsenal[0] = null
		_par_space = null
		_par_trace = null
		_par_trace_glass = null

	## No native sight scan while brains think in parallel: gs-bot gives it only to the main thread, so the
	## brains that happened to run there scanned natively and the rest in script, a mix that changed run to run.
	func senses(all: Array) -> Object:
		return null if par else super(all)

	func _glass_of_trace() -> GSMapGlassSight:
		return _par_trace_glass

	func _ray_par(from: Vector3, to: Vector3, mask: int) -> Dictionary:
		# One query for every worker: it is filled and asked under the ray lock the rays already take.
		_ray_lock.lock()
		var q := _par_query
		q.from = from
		q.to = to
		q.collision_mask = mask
		q.exclude = _par_trace.exclude_rids
		var result := _par_space.intersect_ray(q)
		_ray_lock.unlock()
		return result

	func _wall_par(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
		var found := {}
		if not _par_physics:
			# GSTrace.ray with no hitboxes is this world ray (the observer is called below, on the main thread).
			var flat: GSHitbox.Hit = _par_trace.call(&"_world_ray", from, dir, reach)
			if flat.ok():
				found = {"normal": flat.normal, "distance": flat.distance}
		else:
			var glass := _glass_of_trace()
			var base: int = _par_trace.collision_mask
			var result := _ray_par(from, from + dir * reach, glass.shot_mask(from, base) if glass != null else base)
			if not result.is_empty():
				found = {"normal": result["normal"], "distance": from.distance_to(result["position"])}
		if _par_observe:
			_par_lock.lock()
			var job: int = _par_job.get(OS.get_thread_caller_id(), -1)
			if not _par_rays.has(job):
				_par_rays[job] = []
			(_par_rays[job] as Array).append([from, dir, float(found["distance"]) if not found.is_empty() else reach])
			_par_lock.unlock()
		return found

	func wall_ahead(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
		if par:
			return _wall_par(from, dir, reach)
		var t_wall := Time.get_ticks_usec()
		var found := _wall_ahead(from, dir, reach)
		FcFrameProbe.add(&"bot_wall_ray", t_wall)
		return found

	func _wall_ahead(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
		var trace := _shot_trace()
		if trace == null:
			return {}
		var hit := trace.ray(from, dir, reach)
		if not hit.ok():
			return {}
		return {"normal": hit.normal, "distance": hit.distance}

	## The game's shot trace, or null (FcBots' World keeps it a tick at a time).
	func _shot_trace() -> GSTrace:
		var combat: Variant = game.get(&"combat")  # perf-lint: allow dynamic_call World overrides this with its once-a-tick lookup
		var trace: Variant = (combat as Object).get(&"trace") if combat is Object else null  # perf-lint: allow dynamic_call as above
		return trace as GSTrace if trace is GSTrace else null

	const ROAM_PLACES := 24

	## A route that may ride a ramp or walk through a teleport: the mesh's own answer once the
	## map's ride edges are linked into it, the walked corners otherwise.
	func route_detail(from: Vector3, to: Vector3) -> Dictionary:
		return route_detail_as(from, to, 0)

	## [method route_detail] round the hurt volumes that spare the other side ([method _setup_nav_guards]). What the brains ask (gs-bot 95).
	# hot-script: hook gs-bot asks the game for a map's routes here, once per goal change
	func route_detail_as(from: Vector3, to: Vector3, team: int) -> Dictionary:  # perf-lint: allow untyped_array the brain keeps the answer
		if par:
			_par_lock.lock()
			var held := _route_detail(from, to, team)
			_par_lock.unlock()
			return held
		var t_lap := FcFrameProbe.lap_start()
		var detail := _route_detail(from, to, team)
		FcFrameProbe.lap(&"bot_route_detail", t_lap)
		return detail

	func _route_detail(from: Vector3, to: Vector3, team: int = 0) -> Dictionary:
		var surf := surf_for_map()
		if surf != null:
			return surf.route_detail(from, to)
		if _ladders != null and _nav != null and _nav.is_ready():
			if not _nav.joined(from, to):
				return {"points": PackedVector3Array(), "rides": PackedInt32Array()}
			if _search_waits():
				return {"points": PackedVector3Array(), "rides": PackedInt32Array(), "later": true}  # perf-lint: allow alloc the caller owns the answer, as below
			return _nav.route_as(from, to, team) if _guarded else _nav.route(from, to)
		var points := route(from, to)
		var rides := PackedInt32Array()
		rides.resize(points.size())
		rides.fill(-1)
		return {"points": points, "rides": rides}

	## Whether the tick's path searches (FcConfig.bot_path_searches) are spent, so this bot asks again next think. Never on
	## worker threads: which bot waits would hang on their order, and the match with it.
	func _search_waits() -> bool:
		if par or not _budgets:
			return false
		var config := game.get(&"config") as GSConfig  # perf-lint: allow dynamic_call as below
		if config == null:
			return false
		_nav.set(&"searches_per_tick", config.get(&"bot_path_searches"))  # perf-lint: allow dynamic_call as below
		return _nav.call(&"route_waits")  # perf-lint: allow dynamic_call a few asks a tick; gs-bot 82 is above the floor

	## [method surf_for_map] as it was at the first ask of [param tick]: the map and nav checks once a tick, not per bot.
	func surf_at(tick: int) -> FcSurfPilot:
		if tick != _surf_tick or tick < 0:
			_surf_tick = tick
			_surf_now = surf_for_map()
		return _surf_now

	## The map's ride edges, linked into its mesh: null on a built-in map, before the mesh lands,
	## on a map with no surf cache, and on a shell without gs-bot 4 or gs-player-controller 3.
	func surf_for_map() -> FcSurfPilot:
		var nav := _nav_for_map()
		if nav == null:
			return null
		if _surf_looked:
			return _surf if nav.is_ready() else null
		if not _joining and not _link_busy and not nav.is_ready():
			return null
		if _link_stage == 0:
			if not _join_sliced(nav):
				return null
			_link_stage = 1
		# Asked again in the frame of the last join slice or link stage (bots ask more than once a frame): still not yet.
		if _join_frame == Engine.get_process_frames():
			return null
		_join_frame = Engine.get_process_frames()
		if not _link_step(nav):
			return null
		_surf_looked = true
		if GSAddonApi.build_level("gs_bot") < 4 or GSAddonApi.build_level("gs_player_controller") < 3:
			return null
		var t_surf := Time.get_ticks_usec()
		var surf_script := load(FcPaths.rebase("res://game/fc_surf.gd")) as GDScript
		_surf = surf_script.call(&"load_for", game.get("map"), nav) if surf_script != null else null
		FcFrameProbe.add(&"bot_surf_load", t_surf)
		return _surf

	## The edge search for [param nav], once per map. It looks through the bodies of the map's shut doors and hatches (gs-bot 92):
	## the bake already leaves them out ([method FcBspMap.release_mover_hulls]), but the live body still stops a ray, so a spawn
	## left by a hatch had no link.
	func _make_edges(nav: GSBotNav) -> GSBotLinks:
		var links := GSBotLinks.new()
		var shut: Array[RID] = []
		var io: Variant = game.get(&"map_io")
		if is_instance_valid(io) and io.get(&"world") != null:
			var read := GSBotLinks.read(io.get(&"world"))
			for body: CollisionObject3D in read.swing_bodies():
				shut.append(body.get_rid())
			# only the lifts: teleports, doors and ladders are the game's own; an older gs_bot has none
			if &"lifts" in read:
				links.set(&"lifts", read.get(&"lifts"))
		if game.is_inside_tree():
			shut.append_array(FcBotGlass.weak_pane_bodies(game.get_tree()))
		nav.set(&"see_through", shut)
		return links

	## True once the edge search is done; until then one slice per frame, on the main thread (its rays are physics queries).
	## The nav is held unready meanwhile, so bots walk as before the bake landed and route once every edge is in.
	func _join_sliced(nav: GSBotNav) -> bool:
		if not join_edges or GSAddonApi.build_level("gs_bot") < 26:
			_edges = null
			return true
		if not _joining:
			_joining = true
			_edges = _make_edges(nav)
		if par or _join_frame == Engine.get_process_frames():
			return false
		_join_frame = Engine.get_process_frames()
		var t_link := Time.get_ticks_usec()
		var done := _edges.join_step(nav, _join_until(t_link))
		FcFrameProbe.add(&"bot_nav_join", t_link)
		_joining = not done
		return done

	## How many ladders the bots can climb on this map: climb edges in the mesh.
	func ladder_count() -> int:
		if _ladders == null:
			return 0
		var n := 0
		for l: Dictionary in _ladders.ladders:
			n += 1 if l.has("from") else 0
		return n

	## Runs link stage [member _link_stage] on [param nav]; true once the last one (the ladders) is done.
	func _link_step(nav: GSBotNav) -> bool:
		# main thread only (par_begin steps it before the workers start): its map updates are not for a worker
		if par:
			return false
		var t_stage := Time.get_ticks_usec()
		if _link_busy and _link_stage == 2:
			# the ledge climbs' background map update: wait for it a frame at a time, never on this thread
			if not nav.call(&"settled"):  # perf-lint: allow dynamic_call once a frame while loading; named so a gs-bot before release/settled parses
				FcFrameProbe.add(&"bot_nav_ledges", t_stage)
				return false
			_link_busy = false
		if _link_stage == 1:
			_ladders = null
			ladder_fn = Callable()
			# Drops off the rims and hops over gaps join a spawn island the plain bake leaves cut off.
			if join_edges and GSAddonApi.build_level("gs_bot") >= 12:
				if _edges == null:
					_edges = GSBotLinks.new()
					_edges.join(nav)
				_climb_back_ledges(nav)
			FcFrameProbe.add(&"bot_nav_ledges", t_stage)
		elif _link_stage == 2:
			if GSAddonApi.build_level("gs_bot") >= 13:
				extra_waypoints = nav.spread_points(ROAM_PLACES, GSRandomStream.new(7919, &"roam"))
			FcFrameProbe.add(&"bot_nav_roam", t_stage)
		else:
			var done := _link_ladders(nav)
			FcFrameProbe.add(&"bot_nav_ladders", t_stage)
			return done
		_link_stage += 1
		return false

	## Joins the imported map's ladders into [param nav] as one-way climbs and hands the brain their geometry (gs-bot 10);
	## true once done. With gs-bot's background release a slice a frame, the map update on the server's threads.
	func _link_ladders(nav: GSBotNav) -> bool:
		if _ladder_join != null:
			return _link_ladders_sliced(nav)
		var map := game.get(&"map") as FcMap
		var mechanics := map.mechanics if map != null else null
		if GSAddonApi.build_level("gs_bot") < 10 or mechanics == null or mechanics.ladders.is_empty():
			return true
		if _nav_releases:
			_ladder_join = _make_ladder_join(mechanics.ladders)
			_link_busy = true
			return _link_ladders_sliced(nav)
		var links := GSBotLinks.link_ladders(nav, mechanics.ladders)
		if links != null:
			_ladders = links
			ladder_fn = links.ladder_of
		return true

	## A join slice's deadline from [param now_usec]; 0 (no deadline) at [member join_slice_usec] 0.
	static func _join_until(now_usec: int) -> int:
		return now_usec + join_slice_usec if join_slice_usec > 0 else 0

	func _link_ladders_sliced(nav: GSBotNav) -> bool:
		if not _ladder_join.join_step(nav, _join_until(Time.get_ticks_usec())):
			return false
		if int(_ladder_join.joined.get(JOINED_LADDERS, 0)) > 0:
			_ladders = _ladder_join
			ladder_fn = _ladder_join.ladder_of
		_ladder_join = null
		_link_busy = false
		return true

	## The ladder join for [method _link_ladders_sliced], once per map: [param boxes] as GSBotLinks' ladder entries.
	func _make_ladder_join(boxes: Array[AABB]) -> GSBotLinks:
		var join := GSBotLinks.new()
		join.drops = false
		for box: AABB in boxes:
			join.ladders.append({LADDER_BOX: box})
		return join

	## A team map's spawn rooms are walled in, with a ramp that tops out on a ledge over the open floor: bots leave by the drop but, with no way back up, never reach the enemy spawn. Each short drop gets a reverse climb edge, only on a map whose spawns carry a side.
	func _climb_back_ledges(nav: GSBotNav) -> void:
		var map := game.get(&"map") as FcMap
		if map == null:
			return
		var tagged := false
		for index in map.spawns.size():
			if map.spawn_tag(index) != &"":
				tagged = true
				break
		if not tagged:
			return
		nav.begin_batch()
		for ride: Dictionary in nav.rides():
			var drop: float = (ride["from"] as Vector3).y - (ride["to"] as Vector3).y
			if int(ride["id"]) >= LEDGE_CLIMB_ID or drop < 1.0 or drop > LEDGE_CLIMB_MAX:
				continue
			nav.add_ride(ride["to"], ride["from"], LEDGE_CLIMB_ID + int(ride["id"]), 3.0)
		if _nav_releases:
			# the one map update on the server's threads; _link_step waits for settled() in the next frames
			nav.call(&"release", true)  # perf-lint: allow dynamic_call once per map; named so a gs-bot before release/settled parses
			_link_busy = true
		else:
			nav.end_batch()

	## Starts the mesh bake and, once it has landed, loads the ride edges; true when both are done. Called every frame while loading, it keeps that work out of the first bot tick.
	func warm() -> bool:
		var nav := _nav_for_map()
		if nav == null:
			return true
		# The nav is held unready while the edge search is sliced, so a held nav still steps it here.
		if not nav.is_ready() and not _joining and not _link_busy:
			return false
		surf_for_map()
		return _surf_looked

	## The imported map's mesh for the ride recorder (baking it if nothing has asked yet); null on a built-in map.
	func nav_for_rides() -> GSBotNav:
		return _nav_for_map()

	## The corners of a way from [param from] to [param to]: over the navigation graph on a
	## built-in map, over the mesh baked from the brushes on an imported one; empty (walk
	## straight) off either, with no way, or while an imported map's mesh is still baking.
	func route(from: Vector3, to: Vector3) -> PackedVector3Array:
		if par:
			_par_lock.lock()
			var held := _route(from, to)
			_par_lock.unlock()
			return held
		var t_route := Time.get_ticks_usec()
		var corners := _route(from, to)
		FcFrameProbe.add(&"bot_route", t_route)
		return corners

	func _route(from: Vector3, to: Vector3) -> PackedVector3Array:
		var nav := _nav_for_map()
		if nav != null:
			# the server logs an error per query between islands; `joined` answers from the mesh
			return nav.path(from, to) if nav.joined(from, to) else PackedVector3Array()
		var graph := _graph_for_map()
		if graph == null:
			return PackedVector3Array()
		return graph.find_smooth_path(from, to, -1.0, true)

	## The mesh for an imported map ([GSBotNav] baked in the background from [member FcMap.collision_root] on the first route asked),
	## null on a built-in map; bots walk straight until it lands. The tick [method _nav_for_map] last found [member _nav] on, -2 none.
	var _nav_at: int = -2
	## The tick [method _graph_for_map] last found [member _graph] on, -2 none.
	var _graph_at: int = -2

	func _nav_for_map() -> GSBotNav:
		# Asked by every bot many times a tick: a mesh found once this tick stands until the next (a map change resets it).
		if _nav_at == _tick and _tick >= 0 and _nav != null:
			return _nav
		_nav_at = -2
		var map := game.get(&"map") as FcMap
		if map == null or not map.is_imported():
			return null
		if _nav != null and _nav_map == map:
			_nav_at = _tick
			return _nav
		# An older shell's gs-bot has no background bake, and baking in the tick is seconds:
		# its bots walk straight, as they did before.
		if GSAddonApi.build_level("gs_bot") < 3:
			return null
		var root := map.collision_root
		if root == null or not root.is_inside_tree():
			return null
		if _nav != null:
			_nav.clear()
		_free_nav_source(_nav_source)
		_nav = GSBotNav.new()
		_setup_nav_release(_nav, map)
		_nav_map = map
		_surf = null
		_surf_looked = false
		_ladders = null
		_edges = null
		_joining = false
		_link_stage = 0
		_link_busy = false
		_ladder_join = null
		var body := _body_tunables()
		FcHostStages.mark("nav: source")
		var source := map.nav_source()
		FcHostStages.mark("nav: source read")
		# gs-bot parses the source over the next frames, so it lives until the bake reports back.
		_nav_source = source
		var started := _nav.bake_in_background(source if source != null else root, {"radius": _nav_radius(map, body.radius), "height": body.stand_height, "climb": body.step_height, "cell": _nav_cell(map), "tile": _nav_tile(map)}, 0, [], _on_nav_baked.bind(source))
		FcHostStages.mark("nav: bake started")
		if not started.ok:
			_free_nav_source(source)
			GSLog.warn(CHANNEL, "bots cannot route on this map", {"map": String(map.id), "error": started.error.message})
		_nav_at = _tick
		return _nav

	## Asks [param nav] once whether its gs-bot has the background release, so the link stages call no has_method.
	func _setup_nav_release(nav: GSBotNav, map: FcMap) -> void:
		_nav_releases = nav.has_method(&"settled")
		_setup_nav_hurts(nav, map)

	## Cuts the hurt volumes of [param map] out of the coming bake (cp-train's ground between its trains). A map with a ride
	## cache is left whole: the cache is tied to the exact mesh it was made on.
	func _setup_nav_hurts(nav: GSBotNav, map: FcMap) -> void:
		_guarded = false
		var io: Variant = game.get(&"map_io")
		if GSAddonApi.build_level("gs_bot") < 93 or _has_ride_cache(map) or not is_instance_valid(io) or io.get(&"world") == null:
			return
		var links := GSBotLinks.read(io.get(&"world"), {"lethal": HURT_AVOID, "guard": HURT_GUARD})
		links.carve(nav)
		if GSAddonApi.build_level("gs_bot") >= 95:
			_setup_nav_guards(nav, links.guarded, io)

	## Keeps each side in play off the ground of the hurt volumes that hurt it and spare another. A volume whose filter does
	## not ask for the team is left alone, and so is a side the map's filters do not know (a free for all): neither is hurt by side.
	# hot-script: once per map bake
	func _setup_nav_guards(nav: GSBotNav, guarded: Array[Dictionary], io: Object) -> void:
		var map_io := (io.get(&"world") as Object).get(&"io") as GSMapIO
		var kept := {}
		for hurt in guarded:
			var found := map_io.find(str(hurt["filter"]))
			var filter: GSMapFilter = found[0] as GSMapFilter if not found.is_empty() else null
			if filter == null or not filter.team_based(map_io):
				continue
			for side: GSTeam in game.call(&"teams"):
				var source_team: int = io.call(&"source_team_of", side.id)
				if source_team != 0 and filter.passes(map_io, {"team": source_team}):
					var boxes: Array[AABB] = kept.get_or_add(side.id, [] as Array[AABB])
					boxes.append(hurt["box"])
		for team: int in kept:
			nav.keep_off(team, kept[team])
		_guarded = not kept.is_empty()

	# hot-script: one file probe per map bake, never per tick
	func _has_ride_cache(map: FcMap) -> bool:
		return FileAccess.file_exists(FcPaths.rebase(SURF_CACHE) % String(map.id))

	## The bake's voxel size for [param map]: its [constant NAV_CELL_BY_MAP] entry, else [constant NAV_CELL_DEFAULT].
	func _nav_cell(map: FcMap) -> float:
		return NAV_CELL_BY_MAP.get(map.id, NAV_CELL_DEFAULT)

	## The bake's agent radius for [param map]: its [constant NAV_RADIUS_BY_MAP] entry, else the body's [param radius].
	func _nav_radius(map: FcMap, radius: float) -> float:
		return NAV_RADIUS_BY_MAP.get(map.id, radius)

	## The bake's tile side for [param map]: 0, gs-bot's auto (tiled past its span budget), unless the map has a surf
	## ride cache: its edges were planned on the one-grid bake's polygons ([code]fc_surf.gd[/code] skips a cache whose
	## bake id differs), so it stays [constant GSBotNavTiles.ONE_GRID] (surf geometry is sparse in spans).
	func _nav_tile(map: FcMap) -> float:
		return GSBotNavTiles.ONE_GRID if _has_ride_cache(map) else 0.0

	## The bake's [code]done[/code]: its parse is over, so the source it read can go.
	func _on_nav_baked(_result: GSResult, source: Variant) -> void:
		FcHostStages.mark("nav: baked")
		_free_nav_source(source)

	## Untyped: the holder may already be freed (a map change frees the map under it).
	func _free_nav_source(source: Variant) -> void:
		if is_instance_valid(source):
			(source as Object).free()
		if is_same(_nav_source, source):
			_nav_source = null

	func walkable_near(at: Vector3) -> Vector3:
		if par:
			_par_lock.lock()
			var held := super(at)
			_par_lock.unlock()
			return held
		var t_lap := FcFrameProbe.lap_start()
		var spot := super(at)
		FcFrameProbe.lap(&"bot_walkable", t_lap)
		return spot

	func drops() -> Array:
		if par:
			_par_lock.lock()
			var held := _drops_now()
			_par_lock.unlock()
			return held
		var t_lap := FcFrameProbe.lap_start()
		var lying := _drops_now()
		FcFrameProbe.lap(&"bot_drops", t_lap)
		return lying

	## The drop list, built once a tick: nothing moves a drop while the brains of a tick think (the callers only read it).
	func _drops_now() -> Array:
		if _tick < 0 or _drops_tick != _tick:
			_drops_held = super.drops()
			_drops_tick = _tick
		return _drops_held

	func ladder(ride_id: int) -> Dictionary:
		if par:
			_par_lock.lock()
			var held := super(ride_id)
			_par_lock.unlock()
			return held
		return super(ride_id)

	## A body as the map moves it: a live player's, or Fatal Contact's own.
	## arena_npcs reaches the map, and so this file again; it is loaded when first asked for.
	func _npcs() -> GDScript:
		return load(FcPaths.rebase("res://game/fc_npcs.gd")) as GDScript

	func _body_tunables() -> GSFpsTunables:
		for p: Object in game.call("players"):
			var controller: Variant = p.get("controller")
			var tunables: Variant = (controller as Object).get("tunables") if controller is Object else null
			if tunables is GSFpsTunables:
				return tunables
		return (load(FcPaths.rebase("res://game/fc_player.gd")) as GDScript).call("fc_tunables")

	## Keeps [param def]'s flight speed in [member _leads]; false when its bullets do not fly. Once per gun; after that only a
	## changed ballistics cvar touches it.
	func _make_lead(def: GSWeaponDef) -> bool:
		if not GSWeaponTrajectory.is_simulated(def.tuning as GSWeaponBallistics):
			return false
		var rules: GSWeaponBallisticsRules = game.combat_feel.ballistics
		if not rules.changed.is_connected(_on_bullet_rules):
			var _err := rules.changed.connect(_on_bullet_rules)
		_leads[def] = GSWeaponBallistics.new()
		_on_bullet_rules()
		return true

	func _on_bullet_rules() -> void:
		var rules: GSWeaponBallisticsRules = game.combat_feel.ballistics
		for def: GSWeaponDef in _leads:
			_leads[def].speed = (def.tuning as GSWeaponBallistics).muzzle_velocity * rules.velocity if rules.enabled else 0.0

	func _graph_for_map() -> GSNpcNavGraph:
		if _graph_at == _tick and _tick >= 0 and _graph != null:
			return _graph
		_graph_at = -2
		var map := game.get(&"map") as FcMap
		if map == null or map.is_imported():
			return null
		if _graph != null and _graph_map == map:
			_graph_at = _tick
			return _graph
		_graph_map = map
		_graph = null
		var horde: Variant = game.get("horde")
		var data: Variant = (horde as Object).get("nav") if horde is Object else null
		if not (data is GSNpcNavData) or not (data as GSNpcNavData).matches(_npcs().digest_of(map)):
			data = _npcs().nav_for(map)
		var graph := GSNpcNavGraph.new()
		if (data as GSNpcNavData).validate().ok and graph.rebuild(data).ok:
			_graph = graph
		_graph_at = _tick
		return _graph


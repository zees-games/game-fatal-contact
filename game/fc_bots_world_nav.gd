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
	## What the bots see and the ways they walk, asked in gs-sim.
	var _sight: Object = GSNativeHooks.make(&"GSSimFcSight", "bots see nothing")
	var _ways: Object = GSNativeHooks.make(&"GSSimFcBotNav", "bots find no way")
	var _tick: int = -1
	## The graph bots walk on and the map it was built for: the horde's when it has one,
	## built here on a built-in map when it does not, none on an imported map.
	var _graph: GSNpcNavGraph = null
	var _graph_map: Object = null
	## An imported map's walkable mesh, baked from its brushes in the background, and the map
	## it is for. See [method _load_nav].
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
	## GodotPhysics3D answers every query out of buffers the space shares, so rays go one at a time.
	var _ray_lock := Mutex.new()
	## Whether each [GSWeaponDef]'s behaviour is the projectile one ([method _projectile_tuning_of]); its speed is read live.
	var _projectile_def: Dictionary[GSWeaponDef, bool] = {}
	## For each gun whose bullets fly: a ballistics of its own whose `speed` is how fast a round flies now, 0 while guns hit at once.
	var _leads: Dictionary[GSWeaponDef, GSWeaponBallistics] = {}
	# native-twin: GSSimFcSight.wall_ahead
	func wall_ahead(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
		return _sight.wall_ahead(self, from, dir, reach)

	const ROAM_PLACES := 24

	## A route that may ride a ramp or walk through a teleport: the mesh's own answer once the
	## map's ride edges are linked into it, the walked corners otherwise.
	# native-twin: GSSimFcBotNav.route_detail_as
	func route_detail(from: Vector3, to: Vector3) -> Dictionary:
		return _ways.route_detail_as(self, from, to, 0)

	## [method route_detail] round the hurt volumes that spare the other side ([method _setup_nav_guards]). What the brains ask (gs-bot 95).
	# native-twin: GSSimFcBotNav.route_detail_as
	func route_detail_as(from: Vector3, to: Vector3, team: int) -> Dictionary:  # perf-lint: allow untyped_array the brain keeps the answer
		return _ways.route_detail_as(self, from, to, team)

	## The map's ride edges, linked into its mesh: null on a built-in map, before the mesh lands,
	## on a map with no surf cache, and on a shell without gs-bot 4 or gs-player-controller 3.
	## A world may replace it: gs-sim's bot tick asks once a tick and keeps the answer in _surf_now.
	# native-twin: GSSimFcBotNav.surf
	func surf_for_map() -> FcSurfPilot:
		return _ways.surf(self)

	## Steps the join of [param nav]'s edges, a slice or a stage a frame, and loads the ride edges once it is done; null until then.
	## gs-sim calls it only while the map's edges are not all in.
	func _load_links(nav: GSBotNav) -> FcSurfPilot:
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
		if _join_frame == Engine.get_process_frames():
			return false
		_join_frame = Engine.get_process_frames()
		var t_link := Time.get_ticks_usec()
		var done := _edges.join_step(nav, _join_until(t_link))
		FcFrameProbe.add(&"bot_nav_join", t_link)
		_joining = not done
		return done

	## How many ladders the bots can climb on this map: climb edges in the mesh.
	# native-twin: GSSimFcBotNav.ladder_count
	func ladder_count() -> int:
		return _ways.ladder_count(self)

	## Runs link stage [member _link_stage] on [param nav]; true once the last one (the ladders) is done.
	func _link_step(nav: GSBotNav) -> bool:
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
	# native-twin: GSSimFcBotNav.warm
	func warm() -> bool:
		return _ways.warm(self)

	## The imported map's mesh for the ride recorder (baking it if nothing has asked yet); null on a built-in map.
	# native-twin: GSSimFcBotNav.nav
	func nav_for_rides() -> GSBotNav:
		return _ways.nav(self)

	## The corners of a way from [param from] to [param to]: over the navigation graph on a
	## built-in map, over the mesh baked from the brushes on an imported one; empty (walk
	## straight) off either, with no way, or while an imported map's mesh is still baking.
	# native-twin: GSSimFcBotNav.route
	func route(from: Vector3, to: Vector3) -> PackedVector3Array:
		return _ways.route(self, from, to)


	## The mesh for the imported [param map] ([GSBotNav] baked in the background from [member FcMap.collision_root]), begun on
	## the first route asked; bots walk straight until it lands. gs-sim calls it once per map.
	func _load_nav(map: FcMap) -> GSBotNav:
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

	# native-twin: GSSimFcBotNav.walkable_near
	func walkable_near(at: Vector3) -> Vector3:
		return _ways.walkable_near(self, at)

	# native-twin: GSSimFcBotNav.drops
	func drops() -> Array:
		return _ways.drops(self)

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

	## The graph of the built-in [param map]: the horde's when it is this map's, else built here. gs-sim calls it once per map.
	func _load_graph(map: FcMap) -> GSNpcNavGraph:
		_graph_map = map
		_graph = null
		var horde: Variant = game.get("horde")
		var data: Variant = (horde as Object).get("nav") if horde is Object else null
		if not (data is GSNpcNavData) or not (data as GSNpcNavData).matches(_npcs().digest_of(map)):
			data = _npcs().nav_for(map)
		var graph := GSNpcNavGraph.new()
		if (data as GSNpcNavData).validate().ok and graph.rebuild(data).ok:
			_graph = graph
		return _graph

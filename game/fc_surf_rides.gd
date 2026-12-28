extends "fc_ride_source.gd"

## Records the rides real players take between the platforms of a combat surf map, replays them on
## the real motor to keep the ones that land, and gives bots the verified ones to ride.
##
## It is the host side of gs-bot's ride harvest: [method replay_start], [method replay_command],
## [method landing] and [method perturb]. Off unless the server turns `bot_record` on; bots are
## never recorded. Loaded by path, and only on a shell that has gs-bot's recorder.
## Reasoning: gs-bot docs/demonstration-recorder.md, "The first consumer: surf rides".
##
## It also has [method pilot_setup], so the harvest replays a ride as a bot rides it (quantised, tracking and vetoing) while `piloted` is on in [member ride_config]; `GS_BOT_HARVEST_PILOTED=0` replays the commands open loop.

const FcContent := preload("fc_content.gd")
const FcBots := preload("fc_bots.gd")
const FcSurf := preload("fc_surf.gd")
const FcSideLoops := preload("fc_side_loops.gd")

const KIND := "ride"

## How long a rider stays on one island before the ride ends there, seconds. [code]ride_watch.rs[/code] in GameSpice Sim
## decides it and must hold the same number.
const SETTLE_SECONDS := 0.3

## What a hand-planned ride is worth in the book until it is measured.
const SEED_SCORE := 0.5

const ACTION_YAW := 0
const ACTION_MOVE := 1
const ACTION_JUMP := 3

## Dispatches the replay simulator's oracle to the course of the episode being replayed.
class ReplayCourse:
	extends FcSurf.EdgeCourse

	var current: FcSurf.EdgeCourse = null

	func event_at(state: Variant) -> int:
		return current.event_at(state) if current != null else EVENT_NONE


var game: Object = null
var demo: GSBotDemoConfig = null
var ride_config: GSBotRideConfig = null
var schema: GSBotDemoSchema = null
var recorder: GSBotDemoRecorder = null
var store: GSBotDemoStore = null
var harvest: GSBotRideHarvest = null
var book: GSBotRideBook = null
var rng: GSRandomStream = null
var nav: GSBotNav = null
var map: FcSurf.FcMap = null
var tick_rate: float = float(FcContent.TICK_RATE)

## Players' stretches that ended as a ride kept, and as one thrown away, for describe().
var begun: int = 0
var kept: int = 0
var discarded: int = 0
var harvested: int = 0
## Why stretches were thrown away: reason -> count.
var why_not: Dictionary[String, int] = {}

## Who is riding: gs-sim notes every player before the tick and follows its ride after its turn
## ([code]GSSimFcWholeTurn[/code] asks it), and calls the [code]ride_*[/code] methods here. Null without the library: no recording.
var watch: RefCounted = null

var _courses: Dictionary = {}
var _floors: Dictionary[int, int] = {}
var _replay_course: ReplayCourse = null
var _sim: GSFpsSimulator = null
var _dirty: Dictionary[String, bool] = {}
var _job: GSBotRideHarvestJob = null
var _job_key: String = ""
var _job_loaded: Array = []
var _busy: bool = false
var _edge_keys: Dictionary[int, String] = {}
## Ride key -> the course of the first attached edge with that key, so the harvest judges and steers a recording on the course a bot rides it on.
var _edge_courses: Dictionary = {}
var _attached: bool = false


## Cap and target are the recorder's own, so one setting says both how many rides a key keeps and when recordings outrank seeds.
static func ride_config_for(config: GSBotDemoConfig) -> GSBotRideConfig:
	var out := GSBotRideConfig.new()
	out.cap = config.cap
	out.target = config.target
	return out


## The `ride` schema: where the player is and how fast, and the command the server applied.
static func ride_schema() -> GSBotDemoSchema:
	var s := GSBotDemoSchema.make(KIND)
	s.add_observation("position", 3, 100.0).add_observation("velocity", 3, 20.0)
	s.add_action("yaw", 1, 180.0).add_action("move", 2, 1.0).add_action("jump", 1, 1.0, true)
	s.keep_outcomes = PackedStringArray(["landed"])
	return s


## Builds the recorder over [param p_store] for [param p_game] (a server's game); [param p_config] is the layered `bot_record_*` config.
func setup(p_game: Object, p_config: GSBotDemoConfig, p_store: GSBotDemoStore, p_tick_rate: float) -> GSResult:
	game = p_game
	demo = p_config
	store = p_store
	tick_rate = p_tick_rate
	ride_config = ride_config_for(demo)
	var layered := GSBotRideConfig.new()
	if layered.load_layered("").ok:
		ride_config.piloted = layered.piloted
		ride_config.pilot_tracking = layered.pilot_tracking
		ride_config.pilot_horizon = layered.pilot_horizon
	schema = ride_schema()
	recorder = GSBotDemoRecorder.new(demo, store)
	recorder.is_server = true
	recorder.tick_rate = tick_rate
	recorder.include_fn = func(subject: Variant) -> bool:
		var p: Object = game.call(&"player_for", int(subject))
		return p != null and not p.has_meta(&"bot")
	var registered := recorder.register(schema)
	if not registered.ok:
		return registered
	book = GSBotRideBook.new(ride_config)
	rng = GSRandomStream.new(ride_config.seed)
	_replay_course = ReplayCourse.new()
	watch = FcSideLoops.make_native(&"GSSimFcRideWatch", &"before")
	return GSResult.success(self)


## Keys the recorder and the book to the game's current map, with its mesh once baked.
func set_map(p_map: FcSurf.FcMap, p_nav: GSBotNav) -> void:
	map = p_map
	nav = p_nav
	if watch != null:
		watch.clear()
	_courses.clear()
	_floors.clear()
	_edge_keys.clear()
	_edge_courses.clear()
	_dirty.clear()
	_attached = false
	_sim = null
	var id := String(p_map.id)
	var version := str(p_map.call(&"effective_content_version")) if p_map.has_method(&"effective_content_version") else "0"
	recorder.set_map(id, version)
	book.set_map(id, version)


## Lets go of everything that points back at this object, so it frees when the game does.
func release() -> void:
	if recorder != null:
		recorder.include_fn = Callable()
	if _sim != null:
		_sim.oracle = Callable()
	_job = null
	harvest = null
	_sim = null
	_replay_course = null
	book = null
	recorder = null
	store = null
	game = null
	nav = null
	map = null
	if watch != null:
		watch.clear()
	_courses.clear()


## True while recording would happen now.
func is_on() -> bool:
	return recorder != null and watch != null and recorder.is_on() and nav != null and nav.is_ready()


# --- Recording -----------------------------------------------------------------------

## Follows the game's map and the bots' mesh, and hands bots the recorded rides once the surf cache is linked.
func _sync() -> void:
	var current := game.get(&"map") as FcSurf.FcMap
	if current == null or not current.is_imported() or not recorder.config.record:
		return
	var world := FcBots.world_for(game)
	var mesh := world.nav_for_rides()
	if mesh == null:
		return
	if mesh != nav or current != map:
		set_map(current, mesh)
	# warm() is false while the edge search is still sliced, when the surf is not loaded yet.
	if mesh.is_ready() and not _attached and world.warm():
		_attached = true
		var surf := world.surf_for_map()
		if surf != null:
			(surf as FcSurf).rides = self
			attach_surf(surf)


## Once a tick, before the players' loop: follows the map and the bots' mesh, then answers whether the rides record
## ([method is_on]).
func begin_tick() -> bool:
	if recorder == null:
		return false
	_sync()
	if not is_on():
		return false
	if nav._poly_index == null:
		# The watch reads the mesh's islands from the index the mesh makes at its first question.
		nav.island_at(Vector3.ZERO)
	return true


## Before any of [param ids] in [param players] simulates a tick [method begin_tick] answered true for: where each
## stands, which is what its command is judged from.
func before_all(ids: Array, players: Dictionary) -> void:
	watch.before(ids, players)


## Player [param id] left an island, from the standing state [param from]: whether its ride is being recorded.
func ride_began(id: int, from: GSFpsState) -> bool:
	if not recorder.begin(id, KIND, "", encode_state(from)).ok:
		return false
	begun += 1
	return true


## Player [param id]'s ride came to nothing.
func ride_dropped(id: int, reason: String) -> void:
	recorder.cancel(id)
	_discard(reason)


## Player [param id] came to rest on floor [param to] after a ride from floor [param from]; [param far] when it is
## more than a hop between neighbouring floors.
func ride_ended(id: int, from: int, to: int, far: bool) -> void:
	if to == from or not far:
		recorder.cancel(id)
		_discard("same floor" if to == from else "short")
		return
	var key := "%d>%d" % [from, to]
	if recorder.end(id, "landed", key).ok:
		kept += 1
		_dirty[key] = true
	else:
		_discard("not kept")


func _discard(reason: String) -> void:
	discarded += 1
	why_not[reason] = int(why_not.get(reason, 0)) + 1


## The island that names [param island]'s floor: a floor a kerb splits is one place to a rider.
func canonical(island: int) -> int:
	if island < 0:
		return island
	if not _floors.has(island):
		var best := island
		for other in FcSurf.landing_floor(nav, island):
			best = mini(best, other)
		_floors[island] = best
	return _floors[island]


# --- The host the harvest replays on --------------------------------------------------

## The episode's start as a state, and its course made current; null when the key names no island.
func replay_start(ep: GSBotDemoEpisode) -> Variant:
	var course := course_for_key(ep.key)
	if course == null:
		return null
	_replay_course.current = course
	return decode_state(ep.start)


## What only Fatal Contact knows about [param ep]'s edge, for the harvest's pilot: the reference yaw and score of the course a bot rides it on.
func pilot_setup(pilot: GSBotSurfPilot, ep: GSBotDemoEpisode) -> void:
	var course := course_for_key(ep.key)
	if course == null:
		return
	pilot.reference_yaw = course.start_yaw
	pilot.score = course.score


## The reference yaw of ride [param key]'s course, NAN when it has none.
func reference_yaw_for(key: String) -> float:
	var course := course_for_key(key)
	return course.start_yaw if course != null else NAN


## The command for one recorded [param action].
func replay_command(sim: Variant, action: PackedFloat32Array, _state: Variant) -> GSFpsCommand:
	return sim.command(action[ACTION_YAW], Vector2(action[ACTION_MOVE], action[ACTION_MOVE + 1]), action[ACTION_JUMP] > 0.5)


## Landed on the recorded island, fell out or hit a pit, or still going.
func landing(state: Variant, _event: int, _ep: GSBotDemoEpisode) -> int:
	match _replay_course.current.event_at(state):
		GSBotSurfCourse.EVENT_GOAL:
			return GSBotRideHarvest.LANDED
		GSBotSurfCourse.EVENT_PIT, GSBotSurfCourse.EVENT_BELOW:
			return GSBotRideHarvest.FAILED
	return GSBotRideHarvest.GOING


## [param state] moved up to [param metres] sideways and its speed changed by up to [param speed].
func perturb(state: Variant, stream: GSRandomStream, metres: float, speed: float) -> Variant:
	var s: GSFpsState = (state as GSFpsState).duplicate_state()
	s.position += Vector3(stream.next_range_f(-metres, metres), 0.0, stream.next_range_f(-metres, metres))
	var flat := Vector3(s.velocity.x, 0.0, s.velocity.z)
	if flat.length() > 0.01:
		var scale := maxf(0.0, flat.length() + stream.next_range_f(-speed, speed)) / flat.length()
		s.velocity = Vector3(flat.x * scale, s.velocity.y, flat.z * scale)
	return s


## The course of ride key "from>to" (island indices), or null when the mesh has no such islands.
func course_for_key(key: String) -> FcSurf.EdgeCourse:
	if _edge_courses.has(key):
		return _edge_courses[key]
	if _courses.has(key):
		return _courses[key]
	var parts := key.split(">")
	var course: FcSurf.EdgeCourse = null
	if parts.size() == 2 and nav != null:
		var islands := nav.islands()
		var a := int(parts[0])
		var b := int(parts[1])
		if a >= 0 and b >= 0 and a < islands.size() and b < islands.size():
			var from := nav.closest((islands[a] as Dictionary)["centre"])
			var to := nav.closest((islands[b] as Dictionary)["centre"])
			course = FcSurf.course_for(map, nav, from, to)
			if course.landing_island < 0:
				course = null
	_courses[key] = course
	return course


## A harvest over [param p_sim], whose oracle follows the episode being replayed.
func make_harvest(p_sim: GSFpsSimulator) -> GSBotRideHarvest:
	p_sim.oracle = _replay_course.event_at
	_sim = p_sim
	harvest = GSBotRideHarvest.new(ride_config, schema, p_sim, self)
	return harvest


## The harvest on [param controller]'s motor over the map's brushes, as an edge's veto runs.
func harvest_on(controller: GSFpsController) -> GSBotRideHarvest:
	var surf := FcSurf.new()
	surf.map = map
	surf.nav = nav
	var edge := FcSurf.Edge.new()
	edge.course = _replay_course
	var p_sim := surf._sim_for(edge, controller)
	if p_sim == null:
		return null
	return make_harvest(p_sim)


# --- State as plain values ------------------------------------------------------------

## Every field of the motor state as JSON-safe values. A name starting with "_" is the
## state's own storage (gs-player-controller 37's packed `_f`), already written through
## the named fields that read it, so it is skipped.
static func encode_state(state: GSFpsState) -> Dictionary:
	var out := {}
	for prop: Dictionary in state.get_property_list():
		if int(prop["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		if String(prop["name"]).begins_with("_"):
			continue
		var v: Variant = state.get(prop["name"])
		match typeof(v):
			TYPE_VECTOR3:
				out[prop["name"]] = [v.x, v.y, v.z]
			TYPE_STRING_NAME:
				out[prop["name"]] = String(v)
			TYPE_ARRAY:
				out[prop["name"]] = (v as Array).map(func(m: Vector2i) -> Array: return [m.x, m.y])
			_:
				out[prop["name"]] = v
	return out


## The state [method encode_state] wrote.
static func decode_state(data: Dictionary) -> GSFpsState:
	var state := GSFpsState.new()
	for name: String in data:
		if name.begins_with("_"):
			continue  # storage an older encoder wrote beside the named fields
		var v: Variant = data[name]
		var have: Variant = state.get(name)
		match typeof(have):
			TYPE_VECTOR3:
				state.set(name, Vector3(float(v[0]), float(v[1]), float(v[2])))
			TYPE_STRING_NAME:
				state.set(name, StringName(v))
			TYPE_ARRAY:
				var mods: Array[Vector2i] = []
				for m: Array in v:
					mods.append(Vector2i(int(m[0]), int(m[1])))
				state.set(name, mods)
			TYPE_INT:
				state.set(name, int(v))
			TYPE_FLOAT:
				state.set(name, float(v))
			_:
				state.set(name, v)
	return state


# --- Harvesting on a running server ----------------------------------------------------

## Call every frame: writes the recorder's queue, and when a key has new recordings replays them a slice at a time.
func process(delta: float) -> void:
	if recorder == null:
		return
	recorder.process(delta)
	if _job != null:
		if not _job.is_settled():
			var _more := _job.step()
		elif not _busy:
			_commit_job()
	elif not _dirty.is_empty() and not _busy and recorder.queued() == 0 and is_on():
		_start_job()


func _start_job() -> void:
	_busy = true
	var key: String = _dirty.keys()[0]
	_dirty.erase(key)
	var loaded: GSResult = await store.load(recorder.map_id, recorder.map_version, KIND, key, 0)
	if loaded.ok:
		var todo := GSBotRideHarvest.unchecked(loaded.value)
		var players: Array = game.call(&"players")
		var made: GSBotRideHarvest = harvest_on(players[0].controller) if not players.is_empty() and not todo.is_empty() else null
		if made != null:
			_job = made.make_job(todo)
			_job_key = key
			_job_loaded = loaded.value
	_busy = false


func _commit_job() -> void:
	_busy = true
	var job := _job
	var key := _job_key
	_job = null
	var committed: GSResult = await harvest.commit(store, _job_loaded, job.verdicts)
	if committed.ok:
		var good := job.verdicts.filter(func(v: Dictionary) -> bool: return v["ok"]).size()
		recorder.note_verified(KIND, key, good)
		harvested += good
		var _loaded: GSResult = await book.load_edge(store, KIND, key, schema, tick_rate, reference_yaw_for(key))
	_busy = false


# --- Riding recorded rides ---------------------------------------------------------------

## Registers [param surf]'s edges in the book as seeds and loads the verified recordings of each.
func attach_surf(surf: Object) -> void:
	for edge: FcSurf.Edge in surf.edges:
		if not edge.linked:
			continue
		var key := edge_key(edge)
		_edge_keys[edge.id] = key
		if not _edge_courses.has(key):
			_edge_courses[key] = edge.course
		book.add_seeded(key, SEED_SCORE, edge.cache)
		var _loaded: GSResult = await book.load_edge(store, KIND, key, schema, tick_rate, reference_yaw_for(key))


## The key recordings of [param edge] are filed under.
func edge_key(edge: FcSurf.Edge) -> String:
	return "%d>%d" % [canonical(nav.island_at(edge.from, 2.0)), canonical(edge.course.landing_island)]


## One of edge [param edge_id]'s rides if a recording is among them; otherwise empty, and the planned cache rides.
func pick(edge_id: int) -> Dictionary:
	var key: String = _edge_keys.get(edge_id, "")
	if key == "" or book.recorded_count(key) == 0:
		return {}
	var entry := GSBotSurfRide.pick(book, key, rng)
	return entry if entry.get("source", "") == GSBotRideBook.RECORDED else {}


## Writes one recorded action into a bot's intent.
func decode(action: PackedFloat32Array, _state: Variant, intent: GSBotIntent) -> void:
	intent.yaw = action[ACTION_YAW]
	intent.move = Vector2(action[ACTION_MOVE], action[ACTION_MOVE + 1])
	intent.jump = action[ACTION_JUMP] > 0.5
	intent.crouch = false
	intent.walk = false


func describe() -> Dictionary:
	return {"on": is_on(), "begun": begun, "kept": kept, "discarded": discarded, "harvested": harvested,
		"open": watch.open() if watch != null else 0, "why_not": why_not, "map": "%s@%s" % [recorder.map_id, recorder.map_version]}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray(["ride recording: %d begun, %d kept, %d discarded, %d verified" % [begun, kept, discarded, harvested]])
	out.append_array(recorder.describe_lines())
	if harvest != null:
		out.append_array(harvest.describe_lines())
	out.append_array(book.describe_lines())
	return out

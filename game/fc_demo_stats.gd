extends "fc_demo_source.gd"

## Records where real players stand (`place`) and how they aim (`engage`), for gs-bot's heatmap and aim statistics.
##
## Off unless `bot_record` is on. A bot is never a subject. An engagement starts when a player first has a living enemy in view and ends at their first hit or when the enemy has been out of view for a moment.

const FcDemoSource := preload("fc_demo_source.gd")

const CHANNEL := "arena.demo_stats"
const PLACE := "place"
const ENGAGE := "engage"

## Seconds after a hit given or taken that a player counts as in a fight.
const FIGHT_HOLD := 3.0

var game: Object = null
var demo: GSBotDemoConfig = null
var store: GSBotDemoStore = null
var recorder: GSBotDemoRecorder = null
var tick_rate: float = 64.0
var heatmap: GSBotDemoHeatmap = null
var stats: GSBotAimStats = null

## A place episode is cut at this many seconds so it reaches the store while the player lives.
var place_span: float = 30.0
var places: int = 0
var engagements: int = 0
## Seconds between reloads of the heatmap and aim statistics while recording, so what players do tonight shapes the bots within the hour.
var refresh_interval: float = 600.0
var refreshes: int = 0

## The samples and the open episodes, gs-sim's: its tick writes them straight here, a script that extends this one through [method after].
var _plays: Object = GSNativeHooks.make(&"GSSimFcDemoStats", "no play statistics are recorded")
var _fight_until: Dictionary = {}
var _map: Object = null
var _roam_cache: Array = [0, PackedVector3Array()]
var _hooked: bool = false
var _hit_sink := Callable()
## Counted by the native tick (gs-sim's world_pass.rs), which also has the recorder write its queue.
var _since_refresh: float = 0.0
var _refreshing: bool = false
## A script extending this one may do more in its own [method after]: it is called for everyone.
var _extended: bool = (get_script() as Script).get_base_script() != FcDemoSource


static func place_schema() -> GSBotDemoSchema:
	var s := GSBotDemoSchema.make(PLACE)
	s.add_observation("position", 3, 100.0).add_observation("fight", 1, 1.0)
	s.add_action("speed", 1, 20.0)
	s.keep_outcomes = PackedStringArray(["span", "died", "left"])
	return s


static func engage_schema() -> GSBotDemoSchema:
	var s := GSBotDemoSchema.make(ENGAGE)
	s.add_observation("error", 1, 30.0).add_observation("fired", 1, 1.0).add_observation("tracking", 1, 30.0)
	s.add_action("turn", 2, 30.0)
	s.keep_outcomes = PackedStringArray(["hit", "kill"])
	return s


## Builds the recorder over [param p_store] for [param p_game]; [param p_config] is the layered `bot_record_*` config.
func setup(p_game: Object, p_config: GSBotDemoConfig, p_store: GSBotDemoStore, p_tick_rate: float) -> GSResult:
	game = p_game
	demo = p_config
	store = p_store
	tick_rate = p_tick_rate
	recorder = GSBotDemoRecorder.new(demo, store)
	recorder.is_server = true
	recorder.tick_rate = tick_rate
	recorder._player_game = weakref(game)
	recorder.include_fn = func(subject: Variant) -> bool:  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
		var p: Object = game.call(&"player_for", (subject as Vector2i).x) if game != null else null
		return p != null and not p.has_meta(&"bot")
	recorder._include_stock = recorder.include_fn
	for schema in [place_schema(), engage_schema()]:
		var registered := recorder.register(schema)
		if not registered.ok:
			return registered
	_fresh_folds()
	if game.has_signal(&"hit_confirmed"):
		_hit_sink = _on_hit if _extended else _plays.hit.bind(self)
		game.connect(&"hit_confirmed", _hit_sink)
		_hooked = true
	return GSResult.success(self)


func release() -> void:
	if _hooked and game != null and game.is_connected(&"hit_confirmed", _hit_sink):
		game.disconnect(&"hit_confirmed", _hit_sink)
	_hit_sink = Callable()
	_hooked = false
	if recorder != null:
		recorder.include_fn = Callable()
	recorder = null
	store = null
	game = null
	_map = null
	if _plays != null:
		_plays.clear()


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func is_on() -> bool:
	return recorder != null and recorder.is_on()


## Whether [method after] reads anything of [param player] (or anyone) this tick: only a human's, while recording.
## It never changes a player, so FcGame's batched loop keeps the other players' idle weapon ticks waiting when false.
func after_reads(player: Object) -> bool:
	return is_on() and not player.has_meta(&"bot")


func whole_turns() -> int:
	if _extended:
		return WHOLE_ALL
	return WHOLE_READ if is_on() else WHOLE_NONE


# hot-script: hook gs-sim calls it only while a demo is recorded
func begin_tick() -> void:
	if is_on():
		_sync_map()


## After [param player] simulated a tick with [param move] and [param fire].
# native-twin: GSSimFcDemoStats.after
func after(id: int, player: Object, move: GSFpsCommand, fire: GSWeaponCommand, tick: int) -> void:
	if _plays != null:
		_plays.after(self, id, player, move, fire, tick)


## [param points] with those in busier cells repeated, so a uniform pick among them roams where people stand. Unchanged until the heatmap holds enough.
func weight_waypoints(points: PackedVector3Array) -> PackedVector3Array:
	return GSSimDemoHeatmap.places(self, points)


## Reloads the heatmap and aim statistics for the current map from the store.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func refresh() -> GSResult:
	if store == null or recorder == null:
		return GSResult.fail(GSError.CODE_STATE, "Not set up.")
	var fresh_heat := _new_heatmap()
	var fresh_stats := _new_stats()
	var folded: GSResult = await fresh_heat.fold_store(store, recorder.map_id, recorder.map_version, ["all", "t1", "t2"])
	if not folded.ok:
		return folded
	folded = await fresh_stats.fold_store(store, recorder.map_id, recorder.map_version, ["all"])
	if not folded.ok:
		return folded
	# Swapped in whole, so waypoints never read a half-folded heatmap.
	heatmap = fresh_heat
	stats = fresh_stats
	_roam_cache = [0, PackedVector3Array()]
	refreshes += 1
	return folded


## The suggested presets for one map version in [param p_store], as lines for a person to review; changes nothing.
static func preset_lines(p_store: GSBotDemoStore, p_map_id: String, p_version: String, min_count: int = 0) -> PackedStringArray:
	var counts: GSResult = p_store.counts(p_map_id, p_version, GSBotAimStats.KIND)
	if not counts.ok:
		return PackedStringArray([str(counts.error.message)])
	var aim := _new_stats()
	aim.map_id = p_map_id
	aim.map_version = p_version
	if min_count > 0:
		aim.min_count = min_count
	var folded: GSResult = await aim.fold_store(p_store, p_map_id, p_version, (counts.value as Dictionary).keys())
	if not folded.ok:
		return PackedStringArray([str(folded.error.message)])
	return aim.describe_lines() + aim.suggest_lines()


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray(["demo stats: %d place, %d engage episodes begun" % [places, engagements]])
	if recorder != null:
		out.append_array(recorder.describe_lines())
	if heatmap != null:
		out.append_array(heatmap.describe_lines())
	return out


func _fresh_folds() -> void:
	heatmap = _new_heatmap()
	stats = _new_stats()
	_roam_cache = [0, PackedVector3Array()]


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
static func _new_heatmap() -> GSBotDemoHeatmap:
	var h := GSBotDemoHeatmap.new()
	h.fight_index = 3
	return h


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
static func _new_stats() -> GSBotAimStats:
	var a := GSBotAimStats.new()
	a.track_index = 2
	return a


## Reloads in the background; one at a time, and a request made meanwhile is dropped.
func _refresh_soon() -> void:
	_since_refresh = 0.0
	if _refreshing:
		return
	_refreshing = true
	var _r: Variant = await refresh()
	_refreshing = false


func _sync_map() -> void:
	var current: Object = game.get("map")
	if current == null or current == _map:
		return
	_map = current
	if _plays != null:
		_plays.clear()
	var version := str(current.call(&"effective_content_version")) if current.has_method(&"effective_content_version") else "0"
	recorder.set_map(str(current.get("id")), version)
	_refresh_soon()


func _on_hit(attacker: int, victim: int, _amount: float, _point: Vector3, _head: bool, lethal: bool) -> void:
	if _plays != null:
		_plays.hit(attacker, victim, _amount, _point, _head, lethal, self)

extends RefCounted

## FC's native server tick (phase P1): gs-sim's `GSSimServerTick` stepped once per tick after the batched players' loop, holding the
## struct-of-arrays player table later phases read (roster order, motor rows, feet). Without
## the library no player ticks, and a library missing a class, method or API level is said once.

## The `GSSimServerTick` API level this needs.
const API := 1
## gs-player-controller's level with [method GSFpsMotorBatch.use_native].
const GSPC_LEVEL := 51
const FcPlayer := preload("fc_player.gd")
const FcPaths := preload("fc_paths.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const CLASS := &"GSSimServerTick"
const METHODS: Array[StringName] = [&"configure", &"motor", &"bind_world", &"begin", &"run_rows", &"step", &"table", &"digest", &"events", &"counters"]

## Ticks stepped natively since start (the suites check it moved).
static var steps := 0
## Suites only: called with this tick and the roster right after every native step, when set.
static var check_step := Callable()
## Ticks begun from the resident state table, with no row packed by script.
static var state_steps := 0

## gs-player-controller's script with every player's controller tick in one call (`fp/nodes/gs_fps_controller_batch.gd`).
const PLAYERS_SCRIPT := "res://addons/gs_player_controller/fp/nodes/gs_fps_controller_batch.gd"
const ROWS_SCRIPT := "res://game/fc_tick_rows.gd"
## Suites only: ticks the batched loop ran as that one call.
static var player_calls := 0

static var _checked := false
static var _ok := false
static var _players_checked := false
static var _players_script: GDScript = null
static var _rows_script: GDScript = null


## A new controllers' batched call, or null without gs-player-controller's script (said loudly once).
static func make_players() -> RefCounted:
	if not _players_checked:
		_players_checked = true
		_players_script = load(PLAYERS_SCRIPT) as GDScript
		if _players_script == null:
			push_error("FcNativeTick: gs_player_controller has no batched players' call; no player ticks")
	return _players_script.new() if _players_script != null else null


## `fc_tick_rows.gd`, which dispatches the event table's rows and the side signals end_tick held in it. Loaded once.
static func rows_dispatch() -> GDScript:
	if _rows_script == null:
		_rows_script = load(FcPaths.rebase(ROWS_SCRIPT)) as GDScript
	return _rows_script

## The `GSSimServerTick` (null until [method start] first answers true).
var native: Object = null
## gs-sim's resident player state (`GSSimPlayerState`), made with [member native].
var state: Object = null
## Each bound player's row by id, and the roster rebuild ([member FcGame._roster_gen]) they were bound at.
var _state_rows: Dictionary[int, FcPlayerRow] = {}
var _state_gen := -1
var _state_ok := false
var _world: Object = null
var _motor: Object = null
## Whether [member native] has `derive` (API 2+), asked once when it is made.
var _native_derives := false
## The batch and events [method start] last handed the native objects (null while off): a tick with the same pair
## makes no calls by name.
var _wired_batch: GSFpsMotorBatch = null
var _wired_events: GSFpsTickEvents = null


## Whether the library has a usable server tick. Checked once; says what is missing when the library is there.
static func available() -> bool:
	if not _checked:
		_checked = true
		_ok = _build_status()
	return _ok


## [method available]'s one look at the library; names what is missing when the library is there.
static func _build_status() -> bool:
	if not GSSim.has(&"motor"):
		return false
	var missing: Array[String] = []
	if not ClassDB.class_exists(CLASS):
		missing.append("class %s" % CLASS)
	else:
		for m in METHODS:
			if not ClassDB.class_has_method(CLASS, m):
				missing.append("%s.%s" % [CLASS, m])
		if missing.is_empty():
			var api: int = ClassDB.class_get_integer_constant(CLASS, &"API")
			if api < API:
				missing.append("%s API %d (have %d)" % [CLASS, API, api])
	if not FcPlayerRow.available():
		missing.append("class %s" % FcPlayerRow.CLASS)
	var level := GSAddonApi.build_level("gs_player_controller")
	if level < GSPC_LEVEL:
		missing.append("gs_player_controller level %d (have %d)" % [GSPC_LEVEL, level])
	if not missing.is_empty():
		push_error("FcNativeTick: the server tick needs %s" % ", ".join(missing))
		return false
	return true


## Whether this tick runs natively; hands [param batch] the tick's resident motor batch and [param events] the tick's
## event derive (gs-sim `GSSimServerTick` API 2, gs-player-controller 52; older ones keep their own), false without the library.
func start(batch: GSFpsMotorBatch, events: GSFpsTickEvents) -> bool:
	if not available():
		return false
	if _wired_batch == batch and _wired_events == events and batch.native() == _motor:
		return true
	return _bind_native(batch, events)


## Hands [param batch] and [param events] the native objects; once per change of either, not per tick.
func _bind_native(batch: GSFpsMotorBatch, events: GSFpsTickEvents) -> bool:
	if native == null:
		native = ClassDB.instantiate(CLASS)
		native.call(&"configure", GSFpsState.Mode.GROUND, GSWeaponAccuracyClass.FLINCH_SEC)
		_motor = native.call(&"motor")
		_native_derives = native.has_method(&"derive")
		state = native.state()
	if batch.native() != _motor:
		var _used := batch.use_native(_motor)
	var derives := events != null and events.has_method(&"use_native")
	if derives and _native_derives and events.call(&"native_table") != native:
		var _derived: bool = events.call(&"use_native", native)
	_wired_batch = batch
	_wired_events = events
	return true


## Whether every player of the roster built at [param gen] has its row in [member state], in roster order.
func state_holds(gen: int) -> bool:
	return _state_ok and state != null and gen == _state_gen


## Gives every player of [param roster] a resident row, drops the rows of those who left and sets the order the tick
## runs them in; false when a player is not built (it has no row).
func _bind_rows(roster: Array[FcPlayer], ids: PackedInt64Array) -> bool:
	var slots := PackedInt64Array()
	var kept: Dictionary[int, FcPlayerRow] = {}
	var whole := true
	for i in range(roster.size()):
		var p := roster[i]
		if p == null or p.controller == null or p.health == null or p.arsenal == null:
			whole = false
			continue
		var id := ids[i]
		var row: FcPlayerRow = p.state_row
		if not row.is_for(state, p.health, p.controller.motor):
			# The id's former player first: a row is one id's.
			if _state_rows.has(id):
				_state_rows[id].release()
			row.bind(state, id, p.team, p.health, p.arsenal, p.controller.motor)
		kept[id] = row
		var _a := slots.append(row.slot)
	for id: int in _state_rows:
		if not kept.has(id):
			_state_rows[id].release()
	_state_rows = kept
	var set_ok: bool = state.set_roster(slots)
	return whole and set_ok

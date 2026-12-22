extends RefCounted

## FC's native server tick (phase P1): gs-sim's `GSSimServerTick` stepped once per tick after the batched players' loop, holding the
## struct-of-arrays player table later phases read (roster order, motor rows, feet). [member enabled] is `sv_native_motor_state`; off,
## or without the library, the loop runs in script, and a library missing a class, method or API level is said once.

## The `GSSimServerTick` API level this needs.
const API := 1
## gs-player-controller's level with [method GSFpsMotorBatch.use_native].
const GSPC_LEVEL := 51
const FcPlayer := preload("fc_player.gd")
const FcContent := preload("fc_content.gd")
const FcPaths := preload("fc_paths.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const CLASS := &"GSSimServerTick"
const METHODS: Array[StringName] = [&"configure", &"motor", &"bind_world", &"begin", &"run_rows", &"step", &"table", &"digest", &"events", &"counters"]

## `sv_native_motor_state`: 1 steps the native tick (with `fc_motor_batch`); 0 the script loop alone.
static var enabled := true
## Ticks stepped natively since start (the suites check it moved).
static var steps := 0
## Suites only: compare the table's weapon column with each player's weapon right after every step, adding up
## [member weapon_rows] `[rows compared, rows differing, rows holding a weapon]`.
static var check_weapons := false
static var weapon_rows := PackedInt64Array([0, 0, 0])
## Suites only (with [member check_weapons]): the resident rows against the script's values after every step, adding up
## `[rows compared, rows differing]`, and what the first differing row held.
static var state_rows := PackedInt64Array([0, 0])
static var state_diff := ""
## Ticks begun from the resident state table, with no row packed by script.
static var state_steps := 0
## Suites only (with [member check_weapons]): events the native tick answered from `events()` after its steps.
static var native_events := 0

## gs-player-controller's level with every player's controller tick in one call (`fp/nodes/gs_fps_controller_batch.gd`).
const PLAYERS_LEVEL := 53
const PLAYERS_SCRIPT := "res://addons/gs_player_controller/fp/nodes/gs_fps_controller_batch.gd"
## gs-player-controller's level whose end_tick holds its surface, modifier and simulated signals in the event table.
const ROWS_LEVEL := 54
const ROWS_SCRIPT := "res://game/fc_tick_rows.gd"
## `sv_native_players`: 1 runs the batched loop's two passes as one gs-player-controller call (with `fc_tick_events`;
## the same states and edges, the fine probe included); 0 the loop's own two passes.
static var players := true
## Suites only: ticks the batched loop ran as that one call.
static var player_calls := 0

static var _checked := false
static var _ok := false
static var _players_checked := false
static var _players_script: GDScript = null
static var _rows_checked := false
static var _rows_script: GDScript = null


## A new controllers' batched call, or null when gs-player-controller is older than [constant PLAYERS_LEVEL] (said
## loudly once; the loop's two passes run instead).
static func make_players() -> RefCounted:
	if not _players_checked:
		_players_checked = true
		var level := GSAddonApi.build_level("gs_player_controller")
		if level < PLAYERS_LEVEL or not ResourceLoader.exists(PLAYERS_SCRIPT):
			push_error("FcNativeTick: sv_native_players 1 needs gs_player_controller level %d (have %d); the loop's two passes run instead" % [PLAYERS_LEVEL, level])
		else:
			_players_script = load(PLAYERS_SCRIPT) as GDScript
	return _players_script.new() if _players_script != null else null


## `fc_tick_rows.gd` when gs-player-controller has [constant ROWS_LEVEL] (its end_tick holds the side signals in the
## event table), else null: the events are dispatched by cursor and the controllers emit their own. Loaded once.
static func rows_dispatch() -> GDScript:
	if not _rows_checked:
		_rows_checked = true
		if GSAddonApi.build_level("gs_player_controller") >= ROWS_LEVEL:
			_rows_script = load(FcPaths.rebase(ROWS_SCRIPT)) as GDScript
	return _rows_script

## The `GSSimServerTick` (null until [method start] first answers true).
var native: Object = null
var _begin_rows := PackedFloat64Array()
## gs-sim's resident player state (`GSSimPlayerState`), null when the rows are packed by script ([method _begin_script]).
var state: Object = null
## Each bound player's row by id, and the roster rebuild ([param gen] of [method step]) they were bound at.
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
## [method table_weapons]' answer, reused.
var _weapon_out := PackedInt64Array([0, 0, 0])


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
	var level := GSAddonApi.build_level("gs_player_controller")
	if level < GSPC_LEVEL:
		missing.append("gs_player_controller level %d (have %d)" % [GSPC_LEVEL, level])
	if not missing.is_empty():
		push_error("FcNativeTick: sv_native_motor_state 1 needs %s; the script loop runs instead" % ", ".join(missing))
		return false
	return true


## Whether this tick runs natively; hands [param batch] the tick's resident motor batch and [param events] the tick's
## event derive (gs-sim `GSSimServerTick` API 2, gs-player-controller 52; older ones keep their own), or takes both
## back when off.
func start(batch: GSFpsMotorBatch, events: GSFpsTickEvents) -> bool:
	var on := enabled and available()
	if on and _wired_batch == batch and _wired_events == events and batch.native() == _motor:
		return true
	return _bind_native(batch, events) if on else _rebind_script(batch, events)


## Hands [param batch] and [param events] the native objects; once per change of either, not per tick.
func _bind_native(batch: GSFpsMotorBatch, events: GSFpsTickEvents) -> bool:
	if native == null:
		native = ClassDB.instantiate(CLASS)
		native.call(&"configure", GSFpsState.Mode.GROUND, GSWeaponAccuracyClass.FLINCH_SEC)
		_motor = native.call(&"motor")
		_native_derives = native.has_method(&"derive")
		if FcPlayerRow.available():
			state = native.state()
	if batch.native() != _motor:
		var _used := batch.use_native(_motor)
	var derives := events != null and events.has_method(&"use_native")
	if derives and _native_derives and events.call(&"native_table") != native:
		var _derived: bool = events.call(&"use_native", native)
	_wired_batch = batch
	_wired_events = events
	return true


## Takes the native objects back from [param batch] and [param events] when the tick is off; once per change.
func _rebind_script(batch: GSFpsMotorBatch, events: GSFpsTickEvents) -> bool:
	if _wired_batch == null and _wired_events == null:
		return false
	if _motor != null and batch.native() == _motor:
		var _taken := batch.use_native(null)
	var derives := events != null and events.has_method(&"use_native")
	if derives and native != null and events.call(&"native_table") == native:
		var _back: bool = events.call(&"use_native", null)
	_wired_batch = null
	_wired_events = null
	return false


## Whether every player of the roster built at [param gen] has its row in [member state], in roster order.
func state_holds(gen: int) -> bool:
	return _state_ok and state != null and gen == _state_gen


## Ends the players' loop: the tick begun from the players' resident rows (or [method _begin_script]'s), the hull world
## bound, one native step [param delta] long. [param gen] moves whenever [param roster] is rebuilt.
func step(roster: Array[FcPlayer], ids: PackedInt64Array, hull_world: Object, delta: float, gen: int) -> void:
	if state != null and gen != _state_gen:
		_state_gen = gen
		_state_ok = _bind_rows(roster, ids)
	if _state_ok:
		var _begun: int = native.begin_state()
		state_steps += 1
	else:
		_begin_script(roster, ids)
	if hull_world != _world:
		_world = hull_world
		native.bind_world(hull_world)
	var _rows: int = native.step(delta)
	steps += 1
	if check_weapons:
		var w := table_weapons(roster)
		for k in range(3):
			weapon_rows[k] += w[k]
		if _state_ok:
			_check_rows(roster)
		if _native_derives:
			var ev: PackedInt64Array = native.events()
			native_events += ev.size() / 4


## Gives every player of [param roster] a resident row, drops the rows of those who left and sets the order the tick
## runs them in; false (the script packs the rows) when a player is not built.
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
			if p._view_owed:
				p.take_view()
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


## The begin rows packed from the script's objects, for a library or addon without the resident state.
func _begin_script(roster: Array[FcPlayer], ids: PackedInt64Array) -> void:
	var n := roster.size()
	var stride := 5
	if _begin_rows.size() != n * stride:
		var _r := _begin_rows.resize(n * stride)
	for i in range(n):
		var p := roster[i]
		var o := i * stride
		_begin_rows[o] = float(ids[i])
		if p == null or p.controller == null or p.health == null:
			_begin_rows[o + 1] = -1.0
			_begin_rows[o + 2] = 0.0
			_begin_rows[o + 3] = 0.0
		else:
			_begin_rows[o + 1] = float(p.controller.motor.batch_slot)
			_begin_rows[o + 2] = 1.0 if p.health.alive else 0.0
			_begin_rows[o + 3] = p.health.health
		_begin_rows[o + 4] = float(weapon_of(p))
	native.begin(_begin_rows)


## Suites only: the resident rows and what others sense from them, against the script's objects, value for value.
func _check_rows(roster: Array[FcPlayer]) -> void:
	var table: PackedFloat64Array = native.table()
	var senses: PackedFloat64Array = state.senses()
	var stride: int = ClassDB.class_get_integer_constant(CLASS, &"TABLE_STRIDE")
	var wide: int = ClassDB.class_get_integer_constant(FcPlayerRow.CLASS, &"SENSE_STRIDE")
	var aim := FcPlayerRow.CHEST * FcPlayer.stand_height() / 1.8
	for i in range(roster.size()):
		var p := roster[i]
		var alive := 1.0 if p.health.alive else 0.0
		var at := p.controller.state.position
		var want: Array[float] = [float(p.player_id), p.health.health, float(p.controller.motor.batch_slot), alive,
			float(p.player_id), alive, float(p.team), p.health.health / p.health.max_health, FcPlayer.eye_height(), aim]
		var have: Array[float] = []
		if table.size() == roster.size() * stride and senses.size() == roster.size() * wide:
			var t := i * stride
			var s := i * wide
			have = [table[t], table[t + 10], table[t + 12], float(int(table[t + 9]) & 1),
				senses[s], senses[s + 1], senses[s + 3], senses[s + 4], senses[s + 5], senses[s + 6]]
			# The motor row is the feet of a player who has one.
			if senses[s + 2] != 0.0 and alive != 0.0:
				want.append_array([at.x, at.y, at.z])
				have.append_array([senses[s + 7], senses[s + 8], senses[s + 9]])
		state_rows[0] += 1
		if have != want:
			state_rows[1] += 1
			if state_diff == "":
				state_diff = "tick %d player %d: native %s, script %s" % [steps, p.player_id, have, want]


## The table's weapon column for [param p]: the weapon in hand as [method FcContent.weapon_index] (0 for none), what
## `net_weapon` carries.
static func weapon_of(p: FcPlayer) -> int:
	if p == null or p.arsenal == null:
		return 0
	var def := p.arsenal.current_def()
	return FcContent.weapon_index(def.id) if def != null else 0


## The last step's table rows against [method weapon_of] the [param roster] player in that row:
## `[rows compared, rows differing, rows holding a weapon]`.
## The answer is one reused array, overwritten by the next call.
func table_weapons(roster: Array[FcPlayer]) -> PackedInt64Array:
	_weapon_out.fill(0)
	if native == null:
		return _weapon_out
	var table: PackedFloat64Array = native.table()
	var stride: int = ClassDB.class_get_integer_constant(CLASS, &"TABLE_STRIDE")
	var n := mini(roster.size(), table.size() / stride)
	for i in range(n):
		var have := int(table[i * stride + 11])
		_weapon_out[0] += 1
		if have != weapon_of(roster[i]):
			_weapon_out[1] += 1
		if have > 0:
			_weapon_out[2] += 1
	return _weapon_out

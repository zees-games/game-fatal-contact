extends RefCounted

## The kill view's rows of every due player in one gs-sim call ([code]GSSimKillViewBatch[/code]): position, stance, speed and a
## lent weapon's cone come from the state gs-sim already holds, the rest is written on change ([class Row]).
## [method take] records every player whose row still holds from his own objects; the rest pass [method add] one by one.
## [method add] declines a player the script must build; [method flush] stores the others' samples in the ring's own tracks.

const KillPov := preload("fc_kill_pov.gd")
const FcPlayer := preload("fc_player.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcWalkViews := preload("fc_walk_views.gd")
const CHANNEL := "arena.killpov"
const CLASS := &"GSSimKillViewBatch"
## The class's layout level this file writes for.
const API := 1
## gs-weapon's level with [method GSWeaponArsenal.cooling_lent], the later of the two loans.
const GSW_LEVEL := 83
## The cone gs-sim reads from its own loan.
const LENT := -1.0

## cvar [code]sv_killview_native[/code] (default on): off, the script builds every eye.
static var enabled := true
## Samples gs-sim stored since the start (headless_bot_pull asks whether any were).
static var taken := 0
static var _checked := false
static var _ok := false
static var _loans := false

var _batch: Object = null
var _table: Object = null
## Whether the library has [method take]'s calls (gs-sim level 29).
var _takes := false
var _rows: Dictionary[int, Row] = {}
## This record's players and [code][handle, yaw, pitch, spread][/code] each.
var _players: Array[FcPlayer] = []
var _packed := PackedFloat64Array()
## This record's players whose view gs-sim keeps ([code]FcWalkViews[/code]) and [code][handle, spread][/code] each.
var _told_players: Array[FcPlayer] = []
var _told_rows := PackedFloat64Array()


## One player's row in gs-sim and what it was last written from; dropping it untracks.
class Row extends RefCounted:
	var batch: Object
	var takes := false
	var track: Object
	var slot := -1
	var handle := -1
	var weapons: AwWeaponRig
	var arsenal: GSWeaponArsenal
	var tunables: GSFpsTunables
	var player_marks: KillPov.Marks
	var rig_marks: KillPov.Marks
	var lent_idle: Callable
	var lent_cooling: Callable
	var revision := -1
	var held := -2
	var aim := false
	var fire_seq := -1
	var fire_kind := -1
	var player_rev := -1
	var rig_rev := -1
	var stand := 0.0
	var crouch := 0.0
	var radius := 0.0
	var values := PackedFloat64Array()

	func _init(on: Object, p_track: Object, p: FcPlayer, p_takes: bool) -> void:
		batch = on
		takes = p_takes
		track = p_track
		slot = p.state_row.slot
		weapons = p.weapons
		arsenal = p.arsenal
		tunables = p.controller.motor.tunables
		player_marks = KillPov.marks_of(p)
		rig_marks = KillPov.watch_recoil(weapons)
		# By name: an older gs-weapon has neither.
		lent_idle = Callable(arsenal, &"idle_lent")
		lent_cooling = Callable(arsenal, &"cooling_lent")
		values.resize(KillPov.SIZE + 4)
		handle = on.track(p_track, slot)
		if takes:
			on.watch(handle, p, weapons, arsenal, tunables, player_marks, rig_marks)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and batch != null and handle >= 0:
			batch.untrack(handle)

	func is_for(p_track: Object, p: FcPlayer) -> bool:
		return track == p_track and slot == p.state_row.slot and weapons == p.weapons and arsenal == p.arsenal \
				and tunables == p.controller.motor.tunables

	## Writes the values [method KillPov.fill_aux] and [method KillPov.fov_of] would read, when any of them moved:
	## [method GSWeaponArsenal.revision] covers the def, the magazine and the ammo pools.
	func sync(p: FcPlayer) -> void:
		var rev := arsenal.revision()
		var at := arsenal.current_slot()
		if rev == revision and at == held and p.aim_held == aim and weapons.fire_seq == fire_seq \
				and weapons.fire_kind == fire_kind and player_marks.rev == player_rev and rig_marks.rev == rig_rev \
				and tunables.stand_height == stand and tunables.crouch_height == crouch and tunables.radius == radius:
			return
		revision = rev
		held = at
		aim = p.aim_held
		fire_seq = weapons.fire_seq
		fire_kind = weapons.fire_kind
		player_rev = player_marks.rev
		rig_rev = rig_marks.rev
		stand = tunables.stand_height
		crouch = tunables.crouch_height
		radius = tunables.radius
		_fill()
		batch.write(handle, values)
		if takes:
			batch.settle(handle, arsenal.current() != null)

	func _fill() -> void:
		values.fill(0.0)
		var s := arsenal.current()
		if s != null:
			var def := s.def
			values[KillPov.WEAPON] = KillPov.weapon_hash(def.id)
			values[KillPov.MAG] = float(s.magazine) if def.magazine > 0 else 0.0
			values[KillPov.RESERVE] = float(arsenal.ammo().count(def.ammo_type)) if def.ammo_type != &"" else 0.0
		values[KillPov.ADS] = 1.0 if aim else 0.0
		values[KillPov.FIRE_SEQ] = float(fire_seq % 4096)
		values[KillPov.FIRE_KIND] = float(fire_kind)
		values[KillPov.HITS] = float(player_marks.hits % 4096)
		values[KillPov.KICK_PITCH] = rig_marks.kick.x
		values[KillPov.KICK_YAW] = rig_marks.kick.y
		values[KillPov.FLAGS] = KillPov.SIGNED if rig_marks.kick.z > 0.0 else 0
		values[KillPov.SIZE] = player_marks.fov if player_marks.fov > 0.0 else KillPov.DEFAULT_FOV
		values[KillPov.SIZE + 1] = stand
		values[KillPov.SIZE + 2] = crouch
		values[KillPov.SIZE + 3] = radius


static func bind_cvars(add_cvar: Callable) -> void:
	add_cvar.call("sv_killview_native", "1" if enabled else "0", "Record the kill view's samples in gs-sim, in one call for every player due (needs GSSimKillViewBatch); off builds each in script.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_enabled)


static func _set_enabled(_old: String, new_value: String) -> void:
	enabled = new_value.to_float() >= 0.5


## Whether the switch is on and the library has the class at this file's level; what is missing is said once.
static func available() -> bool:
	if not enabled:
		return false
	if not _checked:
		_checked = true
		var have: int = ClassDB.class_get_integer_constant(CLASS, &"API") if ClassDB.class_exists(CLASS) else 0
		_ok = have == API and KillPov.SIZE == GSKillViewRing.AUX and GSKillViewRing.native_track_available()
		_loans = GSAddonApi.build_level("gs_weapon") >= GSW_LEVEL
		if not _ok:
			GSLog.warn(CHANNEL, "sv_killview_native needs %s API %d (have %d) and %s; the script builds the kill view's samples" % [CLASS, API, have, GSKillViewRing.NATIVE_TRACK_CLASS])
	return _ok


## The living players whose turn [param turn] of [param turns] is, from gs-sim's table of [param game]'s roster; null when the
## script walks the players: no table of this tick, or a library older than the call.
func due(game: Node, turns: int, turn: int) -> Variant:
	if not game.has_method(&"state_table"):
		return null
	var table: Object = game.state_table()  # perf-lint: allow dynamic_call one call a tick; a test's game has no table
	if table == null:
		return null
	if table != _table:
		_bind(table)
	if not _batch.has_method(&"due"):
		return null
	var out: Array[FcPlayer] = []
	for id: int in _batch.due(turns, turn):  # perf-lint: allow dynamic_call one call a tick; an older gs-sim lacks it
		var p: FcPlayer = game.player_for(id)  # perf-lint: allow dynamic_call one call per due player
		if p != null:
			out.append(p)
	return out


## Records the players whose turn it is ([method due]) and whose newest sample is old enough, all in one call, and returns the
## ones left for [method add] or the script; null when the library or the game cannot, and the script asks [method due].
func take(game: Node, turns: int, turn: int, time: float, ring: GSKillViewRing, cursor: Vector2) -> Variant:
	if not GSKillViewRing.cache_newest or not game.has_method(&"state_table"):
		return null
	var table: Object = game.state_table()  # perf-lint: allow dynamic_call one call a tick; a test's game has no table
	if table == null:
		return null
	if table != _table:
		_bind(table)
	if not _takes:
		return null
	var told := FcWalkViews.tick if FcWalkViews.held_by(_batch, &"record_told", _table) else -1
	var at := cursor if ring.rules.include_cursor else Vector2.ZERO
	# The gap is GSKillViewRing.is_due's.
	var ids: PackedInt64Array = _batch.take(turns, turn, time, 1.0 / ring.rules.record_hz - 0.0001, at, told, _loans, ring._tracks, ring._newest)
	var stored: Vector2i = _batch.took()
	if stored.x > 0:
		taken += stored.x
		FcWalkViews.used += stored.y
		FcNativePhases.tally(FcNativePhases.SNAPSHOTS, true)
	var out: Array[FcPlayer] = []
	for id in ids:
		var p: FcPlayer = game.player_for(id)  # perf-lint: allow dynamic_call one call per player left
		if p != null:
			out.append(p)
	return out


## Whether gs-sim records [param p] into [param track] at the next [method flush]. False leaves him to the script: no
## track or resident row yet, a state a script wrote since the last tick, a camera whose lens is drawn here, or a mirror.
func add(p: FcPlayer, track: Object) -> bool:
	var owner: FcPlayerRow = p.state_row
	var motor := p.controller.motor
	var state := p.controller.state
	if track == null or owner.slot < 0 or owner._table == null or motor == null or state.batch_dirty or p.mirrored \
			or p.camera != null or p.weapons == null or p.arsenal == null:
		return false
	if owner._table != _table:
		_bind(owner._table)
	var id := p.player_id
	var row: Row = _rows.get(id)
	if row == null or not row.is_for(track, p):
		if not track.is_class(GSKillViewRing.NATIVE_TRACK_CLASS):
			return false
		row = Row.new(_batch, track, p, _takes)
		_rows[id] = row
	row.sync(p)
	# Only a turn of the tick last told: an older view's pitch may have moved since.
	if p._view_owed and p._posture_tick == FcWalkViews.tick and FcWalkViews.held_by(_batch, &"record_told", _table):
		var _h := _told_rows.append(float(row.handle))
		var _c := _told_rows.append(_cone(p, row))
		_told_players.append(p)
		return true
	_pack(p, row.handle, _cone(p, row))
	return true


func _pack(p: FcPlayer, handle: float, cone: float) -> void:
	var at := _packed.size()
	var _r := _packed.resize(at + 4)
	_packed[at] = handle
	_packed[at + 1] = p.controller.state.yaw
	_packed[at + 2] = p.controller.state.pitch
	_packed[at + 3] = cone
	_players.append(p)


## The samples of the players whose view gs-sim keeps; one it declines joins [member _players].
func _flush_told(time: float, ring: GSKillViewRing, cursor: Vector2) -> void:
	var declined: PackedInt32Array = _batch.record_told(time, cursor, FcWalkViews.tick, _told_rows)
	for i in _told_players.size():
		var p := _told_players[i]
		if declined.has(i):
			_pack(p, _told_rows[i * 2], _told_rows[i * 2 + 1])
		else:
			ring._newest[p.player_id] = time
	var stored := _told_players.size() - declined.size()
	taken += stored
	FcWalkViews.used += stored
	_told_players.clear()
	_told_rows.clear()


## Stores the added players' samples at [param time]; returns the ones gs-sim declined, for the script.
func flush(time: float, ring: GSKillViewRing, cursor: Vector2) -> Array[FcPlayer]:
	var left: Array[FcPlayer] = []
	var at := cursor if ring.rules.include_cursor else Vector2.ZERO
	if not _told_players.is_empty():
		_flush_told(time, ring, at)
		if _players.is_empty():
			FcNativePhases.tally(FcNativePhases.SNAPSHOTS, true)
	if _players.is_empty():
		return left
	var declined: PackedInt32Array = _batch.record(time, at, _packed)
	for i in declined:
		left.append(_players[i])
	for p in _players:
		if declined.is_empty() or not left.has(p):
			ring._newest[p.player_id] = time
	taken += _players.size() - declined.size()
	FcNativePhases.tally(FcNativePhases.SNAPSHOTS, declined.is_empty())
	_players.clear()
	_packed.clear()
	return left


func forget(id: int) -> void:
	var _had := _rows.erase(id)


func _bind(table: Object) -> void:
	_rows.clear()
	_table = table
	_batch = ClassDB.instantiate(CLASS)
	_batch.setup(table, GSFpsState.Mode.GROUND)
	_takes = _batch.has_method(&"take")


## The aux's spread for [param p]: [constant LENT] where the weapon's state is in gs-sim, so asking does not take it back.
static func _cone(p: FcPlayer, row: Row) -> float:
	var arsenal := row.arsenal
	if row.held < 0 or arsenal.current() == null:
		return 0.0
	var rules: Variant = arsenal.spread_rules
	if _loans and rules != null and rules.enabled and (row.lent_idle.call() or row.lent_cooling.call()):  # perf-lint: allow dynamic_call one call per due player; gs-weapon 83 may be absent
		return LENT
	return p.spread_degrees()

extends RefCounted

## The kill view's rows of every due player in one gs-sim call ([code]GSSimKillViewBatch[/code]): gs-sim's own position,
## stance, speed and lent cone, the rest read from the player's own objects. [method take] records every player it watches
## ([class Row]), watches the ones it does not yet, and returns those the script must build.

const KillPov := preload("fc_kill_pov.gd")
const FcPlayer := preload("fc_player.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const CHANNEL := "arena.killpov"
const CLASS := &"GSSimKillViewBatch"
## The native track gs_replay's ring hands out.
const TRACK_CLASS := &"GSSimKillViewTrack"
## The class's layout level this file writes for.
const API := 1
## gs-weapon's level with [method GSWeaponArsenal.cooling_lent], the later of the two loans.
const GSW_LEVEL := 83

## Samples gs-sim stored since the start (headless_bot_pull asks whether any were).
static var taken := 0
static var _checked := false
static var _ok := false
static var _loans := false

var _batch: Object = null
var _table: Object = null
var _rows: Dictionary[int, Row] = {}


## One player's row in gs-sim and the objects it is read from; dropping it untracks.
class Row extends RefCounted:
	var batch: Object
	var track: Object
	var slot := -1
	var handle := -1
	var weapons: AwWeaponRig
	var arsenal: GSWeaponArsenal
	var tunables: GSFpsTunables

	func _init(on: Object, p_track: Object, p: FcPlayer) -> void:
		batch = on
		track = p_track
		slot = p.state_row.slot
		weapons = p.weapons
		arsenal = p.arsenal
		tunables = p.controller.motor.tunables
		handle = on.track(p_track, slot)
		on.watch(handle, p, weapons, arsenal, tunables, KillPov.marks_of(p), KillPov.watch_recoil(weapons))

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and batch != null and handle >= 0:
			batch.untrack(handle)

	func is_for(p_track: Object, p: FcPlayer) -> bool:
		return track == p_track and slot == p.state_row.slot and weapons == p.weapons and arsenal == p.arsenal \
				and tunables == p.controller.motor.tunables


## Whether the library has the class at this file's level; what is missing is said once.
static func available() -> bool:
	if not _checked:
		_checked = true
		var have: int = ClassDB.class_get_integer_constant(CLASS, &"API") if ClassDB.class_exists(CLASS) else 0
		_ok = have == API and KillPov.SIZE == GSKillViewRing.AUX and ClassDB.class_exists(TRACK_CLASS)
		_loans = GSAddonApi.build_level("gs_weapon") >= GSW_LEVEL
		if not _ok:
			GSLog.warn(CHANNEL, "the kill view needs %s API %d (have %d) and %s; no kill view samples are built" % [CLASS, API, have, TRACK_CLASS])
	return _ok


## Records the living players whose turn [param turn] of [param turns] is and whose newest sample is old enough, and returns
## the ones the script must build: no track or resident row yet, a state a script wrote since the last tick, a camera whose
## lens is drawn here, or a mirror. Null when the game has no table of its players, and the script walks them itself.
func take(game: Node, turns: int, turn: int, time: float, ring: GSKillViewRing, cursor: Vector2) -> Variant:
	if not game.has_method(&"state_table"):
		return null
	var table: Object = game.state_table()  # perf-lint: allow dynamic_call one call a tick; a test's game has no table
	if table == null:
		return null
	if table != _table:
		_bind(table)
	var at := cursor if ring.rules.include_cursor else Vector2.ZERO
	var left := _take(turns, turn, time, ring, at)
	# A player it did not know: watched from here on, and asked for again, once.
	if _watch(game, left, ring):
		left = _take(turns, turn, time, ring, at)
	var out: Array[FcPlayer] = []
	for id in left:
		var p: FcPlayer = game.player_for(id)  # perf-lint: allow dynamic_call one call per player left
		if p != null:
			out.append(p)
	return out


func _take(turns: int, turn: int, time: float, ring: GSKillViewRing, at: Vector2) -> PackedInt64Array:
	# The gap is GSKillViewRing.is_due's.
	var ids: PackedInt64Array = _batch.take(turns, turn, time, 1.0 / ring.rules.record_hz - 0.0001, at, -1, _loans, ring._tracks, ring._newest)
	var stored: Vector2i = _batch.took()
	if stored.x > 0:
		taken += stored.x
		FcNativePhases.tally(FcNativePhases.SNAPSHOTS, true)
	return ids


## Watches those of [param ids] whose objects are not the ones watched. Whether there was any.
func _watch(game: Node, ids: PackedInt64Array, ring: GSKillViewRing) -> bool:
	var any := false
	for id in ids:
		var p: FcPlayer = game.player_for(id)  # perf-lint: allow dynamic_call one call per player left
		var track: Object = ring._tracks.get(id)
		if p == null or track == null or not track.is_class(TRACK_CLASS) or p.state_row.slot < 0 \
				or p.controller.motor == null or p.weapons == null or p.arsenal == null:
			continue
		var row: Row = _rows.get(id)
		if row == null or not row.is_for(track, p):
			_rows[id] = Row.new(_batch, track, p)
			any = true
	return any


func forget(id: int) -> void:
	var _had := _rows.erase(id)


func _bind(table: Object) -> void:
	_rows.clear()
	_table = table
	_batch = ClassDB.instantiate(CLASS)
	_batch.setup(table, GSFpsState.Mode.GROUND)

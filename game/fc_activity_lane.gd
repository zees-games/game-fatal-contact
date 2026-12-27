extends RefCounted
## The players' last-active column: one gs-sim call ([code]GSSimServerTick.activity_note[/code], API 7) notes the
## roster's activity. Notes reach the records before the idle check, on leave and at a match start; why that is exact:
## docs/native-server-tick.md, Activity column.

const FcNativePhases := preload("fc_native_phases.gd")

var _native: Object = null
var _missing := false
## The roster ids as the column takes them, rebuilt when player_ids() hands a new array.
var _ids := PackedInt64Array()
var _ids_src: Array[int] = []
## The rows on this tick's stride ([method note]).
var _rows := PackedInt32Array()
## The latest tick noted or checked; whether notes wait in the column.
var _now := 0
var _pending := false


## Notes ids[i] active at [param tick] for every rows[i] that is not -1 (the loop's
## "no tick" marker) and on the sv_activity_every [param stride] (offset by id, so
## the notes spread over the ticks).
func note(ids: Array[int], rows: PackedInt32Array, tick: int, stride := 1) -> void:
	if not _lane_ready():
		return
	FcNativePhases.tally(FcNativePhases.PLAYERS, true)
	if not is_same(ids, _ids_src):
		_ids_src = ids
		_ids = PackedInt64Array(ids)
	if stride > 1:
		_rows.resize(rows.size())
		for i in range(mini(ids.size(), rows.size())):
			_rows[i] = rows[i] if posmod(tick + ids[i], stride) == 0 else -1
		rows = _rows
	_native.activity_note(_ids, rows, tick)
	_now = tick
	_pending = true


## Before gs-match's idle check: writes the notes it could misjudge without them.
func hand_over(match_node: GSMatch, tick: int) -> void:
	if _native == null:
		return
	var config := match_node.config
	if config.idle_seconds <= 0.0 or match_node.state != GSMatch.State.LIVE:
		return
	var threshold := int(config.idle_seconds * float(config.tick_rate))
	_now = tick
	_write(match_node, _native.activity_due(tick, threshold))


## Before gs-match forgets the player: its pending note into its record.
func leave(match_node: GSMatch, id: int) -> void:
	if _native == null:
		return
	var noted: int = _native.activity_take(id)
	if noted >= 0:
		_write_one(match_node, id, noted)


## Every pending note into the records (tests and a match (re)start, before its ticks
## count from the start again).
func flush(match_node: GSMatch) -> void:
	if _native != null and _pending:
		_write(match_node, _native.activity_flush())
		_pending = false


func _write(match_node: GSMatch, pairs: PackedInt64Array) -> void:
	for i in range(0, pairs.size(), 2):
		_write_one(match_node, pairs[i], pairs[i + 1])


func _write_one(match_node: GSMatch, id: int, noted: int) -> void:
	var record := match_node.scoreboard.find(str(id))
	# Later than now: stamped before a restart, which the next note overwrites.
	if record != null and (record.last_active_tick < noted or record.last_active_tick > _now):
		record.last_active_tick = noted


func _lane_ready() -> bool:
	if _native != null:
		return true
	if _missing:
		return false
	if not (ClassDB.class_exists(&"GSSimServerTick") and ClassDB.class_has_method(&"GSSimServerTick", &"activity_note")):
		_missing = true
		GSLog.warn(FcNativePhases.CHANNEL, "gs-sim lacks GSSimServerTick.activity_note (API 7): nobody idles out")
		return false
	_native = ClassDB.instantiate(&"GSSimServerTick")
	return true

extends RefCounted
## The players' last-active column: one gs-sim call a tick ([code]GSSimServerTick.activity_note[/code]) notes
## the roster's activity. Notes reach the records before the idle check, on leave and at a match start; why that is exact:
## docs/native-server-tick.md, Activity column.

var _native: Object = GSNativeHooks.make(&"GSSimServerTick", "nobody idles out")
## The latest tick noted or checked; whether notes wait in the column.
var _now := 0
var _pending := false


## Before gs-match forgets the player: its pending note into its record.
func leave(match_node: GSMatch, id: int) -> void:
	if _native == null:
		return
	var noted: int = _native.activity_take(id)
	if noted >= 0:
		_write_one(match_node, id, noted)


## Every pending note into the records (tests and a match (re)start, before its ticks
## count from the start again).
# hot-script: rules runs when a match starts over or a player leaves. Per-tick work here: WRITE IT IN RUST.
func flush(match_node: GSMatch) -> void:
	if _native != null and _pending:
		_write(match_node, _native.activity_flush())
		_pending = false


# hot-script: rules runs when a match starts over or a player leaves. Per-tick work here: WRITE IT IN RUST.
func _write(match_node: GSMatch, pairs: PackedInt64Array) -> void:
	for i in range(0, pairs.size(), 2):
		_write_one(match_node, pairs[i], pairs[i + 1])


# hot-script: rules runs when a match starts over or a player leaves. Per-tick work here: WRITE IT IN RUST.
func _write_one(match_node: GSMatch, id: int, noted: int) -> void:
	var record := match_node.scoreboard.find(str(id))
	# Later than now: stamped before a restart, which the next note overwrites.
	if record != null and (record.last_active_tick < noted or record.last_active_tick > _now):
		record.last_active_tick = noted

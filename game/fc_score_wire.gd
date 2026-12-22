extends RefCounted

## The server's SCORE and TEAM messages, built by GameSpice Sim from the table every scoreboard record writes to.
## Two counters say whether anything changed, so a look on which nothing did walks nobody. The senders keep their script for
## `sv_native_scores 0` and for a GS Match or a library without the table.

## `sv_native_scores`: also who answers the round's score limit and head counts. Safe to switch in the middle of a match.
static var enabled := true

var _board: GSScoreboard = null
var _table: RefCounted = null
## What [member enabled] was when the board was taken.
var _taken_on := false
var _ids: Array[int] = []
var _scores_seen := -1
var _sides_seen := -1


static func bind_cvars(add_cvar: Callable) -> void:
	add_cvar.call("sv_native_scores", "1" if enabled else "0",
		"1: GameSpice Sim keeps the scoreboard's counts, answers the score limit and writes the score and team messages; 0: the script's loops.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_enabled)


static func _set_enabled(_old: String, value: String) -> void:
	enabled = value.to_float() >= 0.5


## Takes up [param board]'s table with [param ids] listed in it. False: the caller's script builds the message.
func open(board: GSScoreboard, ids: Array[int]) -> bool:
	if board != _board or enabled != _taken_on:
		_take(board)
	if _table == null:
		return false
	# A roster change replaces the array, so the same array is the same roster.
	if not is_same(ids, _ids):
		_ids = ids
		_table.call(&"seat", PackedInt64Array(ids))  # perf-lint: allow dynamic_call once per roster change
	return true


## Whether the scores may differ from the last look that asked.
func scores_moved() -> bool:
	var rev: int = _table.call(&"scores_rev")  # perf-lint: allow dynamic_call an optional native class, four times a second
	if rev == _scores_seen:
		return false
	_scores_seen = rev
	return true


## Whether the sides may differ from the last look that asked.
func sides_moved() -> bool:
	var rev: int = _table.call(&"sides_rev")  # perf-lint: allow dynamic_call an optional native class, four times a second
	if rev == _sides_seen:
		return false
	_sides_seen = rev
	return true


## The SCORE body, as `FcEvents.write_scores` writes it.
func score_body() -> PackedByteArray:
	return _table.call(&"score_body")  # perf-lint: allow dynamic_call an optional native class, on a change only


## The TEAM text: `id:side` joined by semicolons.
func sides_text() -> String:
	return _table.call(&"sides_text")  # perf-lint: allow dynamic_call an optional native class, on a change only


## The next look of each sender builds its message: the script has sent one since.
func forget() -> void:
	_scores_seen = -1
	_sides_seen = -1


func _take(board: GSScoreboard) -> void:
	_board = board
	_taken_on = enabled
	_table = null
	_ids = []
	forget()
	if not board.has_method(&"score_table"):
		return
	board.set(&"native_table", enabled)
	_table = board.call(&"score_table")  # perf-lint: allow dynamic_call newer than the pinned GS Match, once per match

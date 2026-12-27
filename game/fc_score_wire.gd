extends RefCounted

## The server's SCORE and TEAM messages, built by GameSpice Sim from the table every scoreboard record writes to.
## Two counters say whether anything changed, so a look on which nothing did walks nobody. Without the table (said once)
## no message is built.

var _board: GSScoreboard = null
var _table: RefCounted = null
var _ids: Array[int] = []
var _scores_seen := -1
var _sides_seen := -1


## Takes up [param board]'s table with [param ids] listed in it. False: there is no table.
func open(board: GSScoreboard, ids: Array[int]) -> bool:
	if board != _board:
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
	_ids = []
	forget()
	_table = board.score_table()
	if _table == null:
		push_error("FcScoreWire: GameSpice Sim is missing or too old (GSSimScoreTable): no scores or sides are sent")

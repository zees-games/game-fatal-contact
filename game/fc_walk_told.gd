extends RefCounted
## The tick's weapon commands told straight to gs-sim's player table by whoever makes them: the bot
## table as it answers, net input in one call. [FcWalkRows] then asks whose command moved without reading one. Only the tick
## the net bridge drives has them; a tick given commands by anyone else asks as before.

const CLASS := &"GSSimPlayerState"
const TABLE_CLASS := &"GSSimBotTable"
## `GSSimPlayerState`'s level with `moved_told`.
const API := 16
const FcPlayerRow := preload("fc_player_row.gd")

## Ticks asked from told commands, for the suites.
static var passes: int = 0
## The table told this tick, null for none.
static var to: Object = null
## The same once every command is told, while the game ticks on them.
static var live: Object = null
static var _ok: int = -1


static func available() -> bool:
	if _ok < 0:
		_ok = 1 if ClassDB.class_exists(CLASS) and ClassDB.class_get_integer_constant(CLASS, &"API") >= API \
				and ClassDB.class_has_method(TABLE_CLASS, &"tell_to") else 0
	return _ok == 1

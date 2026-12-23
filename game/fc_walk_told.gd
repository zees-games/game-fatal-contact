extends RefCounted
## The tick's weapon commands told straight to gs-sim's player table by whoever makes them (cvar sv_native_walk_told): the bot
## table as it answers, net input in one call. [FcWalkRows] then asks whose command moved without reading one. Only the tick
## the net bridge drives has them; a tick given commands by anyone else asks as before.

const CLASS := &"GSSimPlayerState"
const TABLE_CLASS := &"GSSimBotTable"
## `GSSimPlayerState`'s level with `moved_told`.
const API := 16
const FcPlayerRow := preload("fc_player_row.gd")

static var enabled := true
## Ticks asked from told commands, for the suites.
static var passes: int = 0
## The table told this tick, null for none.
static var to: Object = null
## The same once every command is told, while the game ticks on them.
static var live: Object = null
## `player id, buttons, wanted slot` of each player net input drives.
static var _net := PackedInt64Array()
static var _ok: int = -1


static func available() -> bool:
	if _ok < 0:
		_ok = 1 if ClassDB.class_exists(CLASS) and ClassDB.class_get_integer_constant(CLASS, &"API") >= API \
				and ClassDB.class_has_method(TABLE_CLASS, &"tell_to") else 0
	return _ok == 1


## A new tick's commands are about to be made for [param table], the game's resident player state (null: none).
static func begin(table: Object) -> void:
	live = null
	to = table if enabled and FcPlayerRow.resident and available() else null
	if to != null:
		to.begin_told()
		_net.clear()


## Player [param id]'s command as net input left it.
static func net(id: int, fire: GSWeaponCommand) -> void:
	if fire != null:
		_net.append_array(PackedInt64Array([id, fire.buttons, fire.slot]))


## The same for many: `player id, buttons, wanted slot` of each.
static func net_all(told: PackedInt64Array) -> void:
	_net.append_array(told)


## Every command is made: the game may tick on them.
static func seal() -> void:
	if to != null and (_net.is_empty() or to.tell_commands(_net)):
		live = to


## The tick is over; what it was told says nothing about the next.
static func close() -> void:
	live = null
	to = null

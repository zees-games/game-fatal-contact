extends RefCounted
## Where the walked players look, kept by gs-sim (cvar sv_native_walk_views): [FcWalkRows] tells every player's pitch once a
## tick, a settled turn leaves its view there ([code]LEFT_VIEW[/code]), and the net pull, the kill
## view and the weapon contexts read it by slot. A script that asks such a player gets it back with [code]take_view[/code].

const CLASS := &"GSSimPlayerState"
## `GSSimPlayerState`'s level with `tell_pitches`, `aim_view` and `walk_aims_told`.
const API := 18

static var enabled := true
## Ticks told, for the parity suite.
static var passes: int = 0
## Views the net pull and the kill view took from gs-sim, for the same.
static var used: int = 0
## The tick last told, and the table it was told to; null for none.
static var tick: int = -1
static var table: Object = null
static var _ok: int = -1


static func available() -> bool:
	if _ok < 0:
		_ok = 1 if ClassDB.class_exists(CLASS) and ClassDB.class_get_integer_constant(CLASS, &"API") >= API else 0
	return _ok == 1


## Tells [param state] each roster row's pitch for tick [param at], NaN for a player not walked.
static func tell(state: Object, at: int, pitches: PackedFloat64Array) -> bool:
	var told: bool = state.tell_pitches(at, pitches)
	table = state if told else null
	tick = at if told else -1
	if told:
		passes += 1
	return told


## Whether [param batch] can read the views of [param state] through its [param method].
static func held_by(batch: Object, method: StringName, state: Object) -> bool:
	return table != null and table == state and batch.has_method(method)

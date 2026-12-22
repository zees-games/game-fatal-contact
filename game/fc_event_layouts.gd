extends RefCounted

## The layouts of the event bodies gs-sim reads in one call ([code]GSNetReader.read_fields[/code]) in place of one script
## call per field. Every function gives {} when the script must read: the switch is off, gs-net or the library is older, or
## the body was bad (the reader is spent then, so the script's reads give the empty values and ok = false).
## [code]--cl_native_events 0[/code], or [code]?cl_native_events=0[/code] on a page, keeps the script.

const _Probe := preload("fc_frame_probe.gd")

# The row kinds of GSNetReader.Field, by number: an older gs-net has no such enum, and naming it would not parse.
const _UINT := 0.0
const _BOOL := 1.0
const _VARINT := 2.0
const _SVARINT := 3.0
const _RANGE := 4.0
const _FLOAT := 5.0
const _VEC3 := 6.0
const _VEC3_FLOAT := 7.0
const _STRING := 8.0
const _QUAT := 10.0
const _OPTIONAL := 11.0
const _LIST := 12.0
const _MAP := 13.0

const _WORLD := 4096.0

const _MATCH: PackedFloat64Array = [_UINT, 4, 0, 0, _SVARINT, 0, 0, 0, _UINT, 16, 0, 0, _OPTIONAL, 8, 0, 0, _UINT, 16, 0, 0]
const _MATCH_NAMES: PackedStringArray = ["state", "remaining_ticks", "round", "", "score_limit"]
const _NPC: PackedFloat64Array = [_VARINT, 0, 0, 0, _STRING, 64, 0, 0, _VEC3, 24, -_WORLD, _WORLD]
const _NPC_NAMES: PackedStringArray = ["net_id", "kind_id", "position"]
const _RULES: PackedFloat64Array = [_MAP, 0, 0, 0, _STRING, 32, 0, 0, _FLOAT, 0, 0, 0]
const _RULES_NAMES: PackedStringArray = ["rules", "", ""]
const _DROP: PackedFloat64Array = [
	_VARINT, 0, 0, 0, _UINT, 4, 0, 0, _UINT, 16, 0, 0, _VEC3_FLOAT, 0, 0, 0, _VEC3_FLOAT, 0, 0, 0]
const _DROP_NAMES: PackedStringArray = ["id", "kind", "value", "from", "at"]
const _LAUNCH: PackedFloat64Array = [
	_VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _VEC3, 24, -_WORLD, _WORLD, _VEC3, 16, -64, 64,
	_RANGE, 8, 0, 4, _VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _VARINT, 0, 0, 0]
const _LAUNCH_NAMES: PackedStringArray = ["owner", "weapon", "origin", "velocity", "gravity", "fuse", "life", "tick"]
const _BULLET: PackedFloat64Array = [
	_VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _VEC3, 24, -_WORLD, _WORLD, _VEC3, 16, -1500, 1500]
const _BULLET_NAMES: PackedStringArray = ["id", "owner", "weapon", "origin", "velocity"]
const _HIT: PackedFloat64Array = [
	_VARINT, 0, 0, 0, _UINT, 12, 0, 0, _VEC3, 20, -_WORLD, _WORLD, _BOOL, 0, 0, 0, _BOOL, 0, 0, 0,
	_OPTIONAL, 8, 0, 0, _VARINT, 0, -1, 0]
const _HIT_NAMES: PackedStringArray = ["victim_id", "amount", "point", "headshot", "lethal", "", "shot_tick"]
const _STOMP: PackedFloat64Array = [
	_VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _UINT, 8, 0, 0, _VEC3, 20, -_WORLD, _WORLD, _STRING, 64, 0, 0, _STRING, 64, 0, 0]
const _STOMP_NAMES: PackedStringArray = ["attacker_id", "victim_id", "fall_speed", "point", "sound", "effect"]
const _GRENADE: PackedFloat64Array = [
	_UINT, 2, 0, 0, _VEC3, 20, -_WORLD, _WORLD, _RANGE, 8, 0, 63.75, _RANGE, 8, 0, 127.5, _VARINT, 0, 0, 0, _RANGE, 5, 0, 1]
const _GRENADE_NAMES: PackedStringArray = ["fx", "position", "radius", "seconds", "victim", "strength"]
const _SCORES: PackedFloat64Array = [
	_LIST, 6, 512, 0, _VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _SVARINT, 0, 0, 0,
	_VARINT, 0, 0, 0, _MAP, 0, 512, 0, _VARINT, 0, 0, 0, _SVARINT, 0, 0, 0]
const _SCORES_NAMES: PackedStringArray = [
	"rows", "session_id", "kills", "deaths", "assists", "score", "objectives", "teams", "", ""]
const _WEAPON_DROP: PackedFloat64Array = [
	_VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _VARINT, 0, 0, 0, _VEC3, 20, -_WORLD, _WORLD, _QUAT, 9, 0, 0,
	_VEC3, 12, -64, 64, _VARINT, 0, 0, 0, _BOOL, 0, 0, 0, _VARINT, 0, 0, 0]
const _WEAPON_DROP_NAMES: PackedStringArray = [
	"id", "weapon", "magazine", "reserve", "origin", "turn", "velocity", "seconds", "rest", "team"]
const _SETTLED: PackedFloat64Array = [_VARINT, 0, 0, 0, _VEC3, 20, -_WORLD, _WORLD, _QUAT, 9, 0, 0]
const _SETTLED_NAMES: PackedStringArray = ["id", "origin", "turn"]

const _TAKEN: PackedFloat64Array = [_VARINT, 0, 0, 0, _VARINT, 0, 0, 0]
const _TAKEN_NAMES: PackedStringArray = ["id", "taker"]
const _BULLET_END: PackedFloat64Array = [_VARINT, 0, 0, 0]
const _BULLET_END_NAMES: PackedStringArray = ["id"]

## Whether gs-sim reads: -1 until the first event asks. A test may set it to 0 or 1.
static var native: int = -1


static func match_state(reader: GSNetReader) -> Dictionary:
	return _read(reader, _MATCH, _MATCH_NAMES)


static func npc(reader: GSNetReader) -> Dictionary:
	var out := _read(reader, _NPC, _NPC_NAMES)
	if not out.is_empty():
		out["kind_id"] = StringName(out["kind_id"])
	return out


static func rules(reader: GSNetReader) -> Dictionary:
	return _read(reader, _RULES, _RULES_NAMES)


static func drop(reader: GSNetReader) -> Dictionary:
	return _read(reader, _DROP, _DROP_NAMES)


static func launch(reader: GSNetReader) -> Dictionary:
	return _read(reader, _LAUNCH, _LAUNCH_NAMES)


static func bullet(reader: GSNetReader) -> Dictionary:
	return _read(reader, _BULLET, _BULLET_NAMES)


static func hit(reader: GSNetReader) -> Dictionary:
	var out := _read(reader, _HIT, _HIT_NAMES)
	if not out.is_empty() and not out.has("shot_tick"):
		out["shot_tick"] = -1
	return out


static func stomp(reader: GSNetReader) -> Dictionary:
	var out := _read(reader, _STOMP, _STOMP_NAMES)
	if not out.is_empty():
		out["fall_speed"] = float(out["fall_speed"])
	return out


static func grenade_fx(reader: GSNetReader) -> Dictionary:
	return _read(reader, _GRENADE, _GRENADE_NAMES)


static func scores(reader: GSNetReader) -> Dictionary:
	var out := _read(reader, _SCORES, _SCORES_NAMES)
	if not out.is_empty():
		var rows: Array[Dictionary] = []
		rows.assign(out["rows"])
		out["rows"] = rows
	return out


static func weapon_drop(reader: GSNetReader) -> Dictionary:
	return _placed(_read(reader, _WEAPON_DROP, _WEAPON_DROP_NAMES))


static func weapon_settled(reader: GSNetReader) -> Dictionary:
	return _placed(_read(reader, _SETTLED, _SETTLED_NAMES))


static func taken(reader: GSNetReader) -> Dictionary:
	return _read(reader, _TAKEN, _TAKEN_NAMES)


static func bullet_end(reader: GSNetReader) -> Dictionary:
	return _read(reader, _BULLET_END, _BULLET_END_NAMES)


# The origin and the turn of a dropped weapon as the one transform its readers take.
static func _placed(out: Dictionary) -> Dictionary:
	if not out.is_empty():
		var turn: Quaternion = out["turn"]
		var origin: Vector3 = out["origin"]
		out["at"] = Transform3D(Basis(turn), origin)
		out.erase("turn")
		out.erase("origin")
	return out


static func _read(reader: GSNetReader, layout: PackedFloat64Array, names: PackedStringArray) -> Dictionary:
	if native < 0:
		native = 1 if _available(reader) else 0
	if native == 0:
		return {}
	var out: Dictionary = reader.call(&"read_fields", layout, names)
	return out if out["ok"] else {}


static func _available(reader: GSNetReader) -> bool:
	return (reader.has_method(&"read_fields") and ClassDB.class_exists(&"GSSimNetBits")
		and ClassDB.class_has_method(&"GSSimNetBits", &"unpack") and _Probe.launch_value("cl_native_events") != "0")

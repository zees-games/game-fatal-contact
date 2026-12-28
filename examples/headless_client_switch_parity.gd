extends "headless_net_base.gd"

const FcEventLayouts := preload("../game/fc_event_layouts.gd")
const FcDropEvents := preload("../game/fc_weapon_drop_events.gd")

## The client switches no other suite runs both ways: `cl_native_events` and `cl_native_coalesce`.
## Each section FAILS when the library's class is missing.

const SWITCH_SECTIONS := 2


## What a net link hands its bridge.
class Sink extends Node:
	var got: Array[PackedByteArray] = []

	func receive_snapshot(payload: PackedByteArray) -> void:
		got.append(payload)


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	call_deferred("_run")


func _run() -> void:
	print("game-fatal-contact: client switches, native against script")
	_test_events()
	_test_coalesce()
	_build_server()
	_build_client(2, 11)
	_build_client(3, 12)
	_join_everyone()
	_report_sections(_entered, _completed, SWITCH_SECTIONS)


func _canon(value: Variant) -> String:
	if value is Dictionary:
		var keys: Array = (value as Dictionary).keys()
		keys.sort()
		var parts := PackedStringArray()
		for key in keys:
			parts.append("%s:%s" % [var_to_str(key), _canon(value[key])])
		return "{%s}" % ",".join(parts)
	if value is Array:
		var parts := PackedStringArray()
		for item in value:
			parts.append(_canon(item))
		return "[%s]" % ",".join(parts)
	return var_to_str(value)


func _test_events() -> void:
	_section("[cl_native_events: every event body reads the same]")
	var spawn := GSWeaponSpawn.new()
	spawn.owner_entity = 7
	spawn.origin = Vector3(3.5, 1.25, -9.0)
	spawn.velocity = Vector3(12.0, 4.0, -20.0)
	spawn.gravity_scale = 1.0
	spawn.fuse_ticks = 120
	spawn.life_ticks = 400
	spawn.tick = 9001
	var rows: Array[Dictionary] = [{"session_id": 11, "kills": 5, "deaths": 2, "assists": 1, "score": -4, "objectives": 3},
		{"session_id": 12, "kills": 0, "deaths": 9, "assists": 0, "score": 17, "objectives": 0}]
	var at := Transform3D(Basis(Vector3.UP, 0.7), Vector3(4.0, 0.5, -2.0))
	var from := Vector3(1.0, 2.0, 3.0)
	var to := Vector3(-4.0, 0.25, 8.0)
	var cases := [
		["match", FcEvents.write_match(2, 900, 3, 25), FcEvents.read_match, FcEventLayouts.match_state],
		["npc", FcEvents.write_npc(44, &"grunt", to), FcEvents.read_npc, FcEventLayouts.npc],
		["rules", FcEvents.write_rules({"sv_gravity": 800.0, "mp_friendly": 1.0}), FcEvents.read_rules, FcEventLayouts.rules],
		["drop", FcEvents.write_drop(5, 1, 30, from, to), FcEvents.read_drop, FcEventLayouts.drop],
		["taken", FcEvents.write_taken(5, 11), FcEvents.read_taken, FcEventLayouts.taken],
		["launch", FcEvents.write_launch(spawn, 4), FcEvents.read_launch, FcEventLayouts.launch],
		["bullet", FcEvents.write_bullet(9, 11, 3, from, Vector3(40.0, -1.0, 80.0)), FcEvents.read_bullet, FcEventLayouts.bullet],
		["bullet_end", FcEvents.write_bullet_end(9), FcEvents.read_bullet_end, FcEventLayouts.bullet_end],
		["hit", FcEvents.write_hit(12, 34.5, to, true, false, 812), FcEvents.read_hit, FcEventLayouts.hit],
		["hit with no shot tick", FcEvents.write_hit(12, 5.0, from, false, true), FcEvents.read_hit, FcEventLayouts.hit],
		["stomp", FcEvents.write_stomp(11, 12, 9.0, to, "squash", "dust"), FcEvents.read_stomp, FcEventLayouts.stomp],
		["grenade_fx", FcEvents.write_grenade_fx(2, to, 6.0, 3.0, 12, 0.5), FcEvents.read_grenade_fx, FcEventLayouts.grenade_fx],
		["weapon_drop", FcDropEvents.write_weapon_drop(3, 4, 20, 60, at, Vector3(1.0, 3.0, -2.0), 10.0, false, 2),
			FcDropEvents.read_weapon_drop, FcEventLayouts.weapon_drop],
		["weapon_settled", FcDropEvents.write_weapon_settled(3, at), FcDropEvents.read_weapon_settled, FcEventLayouts.weapon_settled],
		["scores", FcEvents.write_scores(rows, {1: -3, 2: 4}), FcEvents.read_scores, FcEventLayouts.scores],
	]
	var was := FcEventLayouts.native
	var available: bool = FcEventLayouts._available(GSNetReader.new(cases[0][1]))
	_check(available, "gs-net and gs-sim read event bodies in one call (GSSimNetBits)")
	for case: Array in cases:
		var bytes: PackedByteArray = case[1]
		var read: Callable = case[2]
		var layout: Callable = case[3]
		FcEventLayouts.native = 0
		var script: Dictionary = read.call(GSNetReader.new(bytes))
		var script_short: Dictionary = read.call(GSNetReader.new(bytes.slice(0, bytes.size() / 2)))
		FcEventLayouts.native = 1
		var answered := available and not (layout.call(GSNetReader.new(bytes)) as Dictionary).is_empty()
		var native: Dictionary = read.call(GSNetReader.new(bytes))
		var native_short: Dictionary = read.call(GSNetReader.new(bytes.slice(0, bytes.size() / 2)))
		_check(answered and bool(script.get("ok", false)) and _canon(script) == _canon(native),
			"%s: the library reads what script reads" % case[0], "%s / %s" % [_canon(script), _canon(native)])
		_check(script_short.get("ok") == native_short.get("ok"), "%s: and agrees on a cut body" % case[0])
	FcEventLayouts.native = was
	_done()


## Three flushes of snapshot parts (several a tick, several ticks a flush, one arriving late) through one link.
func _coalesced(native: bool) -> Array:
	var link := FcNetLink.new()
	var sink := Sink.new()
	link.bridge = sink
	link.coalesce = true
	if not native:
		link._hold = null
	var flushes := [[[10, 0], [10, 1], [11, 0], [12, 0], [12, 1], [12, 2]], [[13, 0]], [[15, 0], [14, 0], [15, 1]]]
	var counts: Array = []
	for parts: Array in flushes:
		for part: Array in parts:
			var payload := PackedByteArray()
			payload.resize(8)
			payload.encode_u32(0, part[0])
			payload.encode_u32(4, part[1])
			link._net_snapshot(payload)
		link._flush_held()
		counts.append([sink.got.size(), link.snapshots_coalesced])
	var out := [var_to_str(sink.got), counts, link.snapshots_received]
	link.bridge = null
	link.free()
	sink.free()
	return out


func _test_coalesce() -> void:
	_section("[cl_native_coalesce: the same snapshots are applied and dropped]")
	var probe := FcNetLink.new()
	_check(probe._hold != null, "gs-sim holds the snapshots (GSSimSnapshotHold)")
	probe.free()
	var was := FcNetLink.coalesce
	var script := _coalesced(false)
	var native := _coalesced(true)
	FcNetLink.coalesce = was
	_check(script[1][-1][0] > 0 and script[1][-1][1] > 0, "script applied some and dropped some", str(script[1]))
	_check(script == native, "the library applies and counts what script does", "%s / %s" % [script[1], native[1]])
	_done()

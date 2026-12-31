extends "headless_net_base.gd"

## Which of a poll's snapshots gs-sim applies.
## Each section FAILS when the library's class is missing.

const SWITCH_SECTIONS := 1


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
	_test_coalesce()
	_report_sections(_entered, _completed, SWITCH_SECTIONS)


## Three flushes of snapshot parts (several a tick, several ticks a flush, one arriving late) through one link.
func _coalesced() -> Array:
	var link := FcNetLink.new()
	var sink := Sink.new()
	link.bridge = sink
	link.coalesce = true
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
	var got: Array = []
	for payload in sink.got:
		got.append([payload.decode_u32(0), payload.decode_u32(4)])
	var out := [got, counts, link.snapshots_received]
	link.bridge = null
	link.free()
	sink.free()
	return out


func _test_coalesce() -> void:
	_section("[of each poll's snapshots the newest tick's are applied, in arrival order]")
	var probe := FcNetLink.new()
	_check(probe._hold != null, "gs-sim holds the snapshots (GSSimSnapshotHold)")
	probe.free()
	var was := FcNetLink.coalesce
	var out := _coalesced()
	FcNetLink.coalesce = was
	_check(out[0] == [[12, 0], [12, 1], [12, 2], [13, 0], [15, 0], [15, 1]], "the newest tick's parts are applied", str(out[0]))
	_check(out[1] == [[3, 3], [4, 3], [6, 4]] and out[2] == 10, "and the older ones are counted as lost", "%s, %s received" % [out[1], out[2]])
	_done()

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

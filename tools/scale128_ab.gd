extends Node

const FcFrameProbe := preload("../game/fc_frame_probe.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcWalkRows := preload("../game/fc_walk_rows.gd")

## scale128's in-process A/B: every N ticks the run flips one switch between its patched side (0) and upstream (1), and the
## report splits the sections, script time and net sim time by side.


## --cellab N: an in-process A/B of gs-sim's binding cell (GSSimCell): every N ticks the run flips between the patched
## cell (side 0, notify only waiters) and upstream's notify-on-every-drop (side 1); the report splits the sections by side.
var _cellab := 0
## --weapab N: the same alternating A/B for gs-weapon's native hitscan spread tick (GSWeaponHitscan.native_tick):
## side 0 ("patched") runs gs-sim's GSSimWeaponSpread, side 1 ("upstream") the GDScript tick.
var _ab_weap := false
## --leanab N: the same alternating A/B for the server's lean players' loop (FcPlayer.lean_tick): side 0 ("patched") lean,
## side 1 ("upstream") every per-player call the long way.
var _ab_lean := false
## --gateab N: the same alternating A/B for gs-weapon's idle gate (GSWeaponBehaviour.idle_gate): side 0 ("patched") 1,
## the cached native rows reused while they provably hold; side 1 ("upstream") 0, every idle row re-read and re-checked.
## --idlegate 2 runs the verify mode instead; the report counts its misses either way.
var _ab_gate := false
## --walkab N: the same alternating A/B for the walk runs beside gs-sim's weapon turns (cvar sv_native_walk_turns): side 0
## ("patched") walks the bodies in runs, side 1 ("upstream") one by one.
var _ab_walk := false
var _ab_side := 0
var _ab_ticks := PackedInt64Array([0, 0])
var _ab_script := PackedFloat64Array([0.0, 0.0])
var _ab_snap := {}
var _ab_acc: Array[Dictionary] = [{}, {}]
var _ab_net: Object = null
var _ab_net_snap := PackedInt64Array([0, 0])
var _ab_net_acc := PackedInt64Array([0, 0, 0, 0])


func _ab_begin() -> void:
	if _cellab <= 0:
		return
	var need := &"GSSimWeaponSpread" if _ab_weap else &"GSSimCell"
	if not _ab_lean and not _ab_gate and not _ab_walk and not ClassDB.class_exists(need):
		push_error("scale128: --%s needs gs-sim's %s" % ["weapab" if _ab_weap else "cellab", need])
		get_tree().quit(1)
		return
	_ab_side = 0
	_ab_ticks = PackedInt64Array([0, 0])
	_ab_script = PackedFloat64Array([0.0, 0.0])
	_ab_acc = [{}, {}]
	_ab_net_acc = PackedInt64Array([0, 0, 0, 0])
	_ab_set(0)
	_ab_take_snap()


func _ab_set(side: int) -> void:
	if _ab_lean:
		FcPlayer.lean_tick = side == 0
	elif _ab_gate:
		GSWeaponBehaviour.idle_gate = 1 if side == 0 else 0
	elif _ab_walk:
		FcWalkRows.turns = side == 0
	elif _ab_weap:
		GSWeaponHitscan.native_tick = side == 0
	else:
		ClassDB.class_call_static(&"GSSimCell", &"set_notify_always", side == 1)


func _ab_take_snap() -> void:
	_ab_snap.clear()
	for k in FcFrameProbe._sections:
		_ab_snap[k] = (FcFrameProbe._sections[k] as PackedInt64Array)[0]
	if _ab_net != null:
		var c: Dictionary = _ab_net.perf_counters()
		_ab_net_snap = PackedInt64Array([int(c[&"server_sim_usec"]), int(c[&"server_ticks"])])


## Adds the window just run to its side and switches the cell to the other side.
func _ab_flush() -> void:
	var acc := _ab_acc[_ab_side]
	for k in FcFrameProbe._sections:
		acc[k] = int(acc.get(k, 0)) + (FcFrameProbe._sections[k] as PackedInt64Array)[0] - int(_ab_snap.get(k, 0))
	if _ab_net != null:
		var c: Dictionary = _ab_net.perf_counters()
		_ab_net_acc[_ab_side * 2] += int(c[&"server_sim_usec"]) - _ab_net_snap[0]
		_ab_net_acc[_ab_side * 2 + 1] += int(c[&"server_ticks"]) - _ab_net_snap[1]


func _ab_flip() -> void:
	_ab_flush()
	_ab_side = 1 - _ab_side
	_ab_set(_ab_side)
	_ab_take_snap()


func _ab_report() -> Dictionary:
	if _cellab <= 0:
		return {}
	_ab_flush()
	_ab_set(0)
	var out := {}
	for side in 2:
		var n := maxi(1, _ab_ticks[side])
		var sec := {}
		for k in _ab_acc[side]:
			sec[String(k)] = snappedf(int(_ab_acc[side][k]) / 1000.0 / n, 0.001)
		out["patched" if side == 0 else "upstream"] = {
			"ticks": _ab_ticks[side], "script_ms": snappedf(_ab_script[side] / 1000.0 / n, 0.001),
			"net_sim_ms": snappedf(_ab_net_acc[side * 2] / 1000.0 / maxi(1, _ab_net_acc[side * 2 + 1]), 0.001),
			"sections_ms": sec,
		}
	var key := "walkab" if _ab_walk else "leanab" if _ab_lean else ("gateab" if _ab_gate else ("weapab" if _ab_weap else "cellab"))
	return {key: out}

extends RefCounted

## What a map's volumes do to one player after the motor moved them: pushes, gravity volumes, conveyors, the ladder and swim
## mode choice and the pit the feet are in. One `GSSimMapPlaces.visit` call a tick; the many-player server turn runs the same
## Rust over its own rows (`fc_roster_turn.gd`). A gs-sim without the class leaves the volumes off and says so once.

const FcNativePhases := preload("../game/fc_native_phases.gd")

const NATIVE := &"GSSimMapPlaces"

## Bit of the first number [method visit] answers: the state was written.
const CHANGED := 1

## Where the pit's index is in [method visit]'s answer; -1 = in none.
const PIT := 1

## What [method visit] answers when nothing could run. Never written to.
static var no_answer := PackedFloat64Array()

static var _warned: bool = false

var _native: Object = null
var _on: bool = false
var _meta := PackedInt64Array([0, 0, 0])
var _extra := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
var _no_hulls: Array = []


func _init() -> void:
	if ClassDB.class_exists(NATIVE):
		_native = ClassDB.instantiate(NATIVE)
	elif not _warned:
		_warned = true
		FcNativePhases.warn_off("map volumes", NATIVE)


## The map's rows, once per map or change of a rule; false when gs-sim is missing or refused them. [param rows] is
## [method FcMapMechanics.places]'s; [param ladder] and [param swim] are the modes' own native tails (empty = none).
# hot-script: rules once per map or tuning change, never in a tick
func set_rows(rows: Array[PackedFloat64Array], pits: PackedFloat64Array, ladder: PackedFloat64Array, swim: PackedFloat64Array) -> bool:
	_on = _native != null and bool(_native.call(&"set_places", rows[0], rows[1], rows[2], rows[3], pits, ladder, swim))
	return _on


## Runs the volumes on [param state], which stood at [param start] when the tick began, and answers
## `[flags, pit or -1, stuck ticks, position, velocity, mode]`; empty when nothing could run.
# native-twin: GSSimMapPlaces.visit
func visit(motor: GSFpsMotor, state: GSFpsState, start: Vector3, wish: Vector3, since_ladder: int, delta: float) -> PackedFloat64Array:
	if not _on:
		return no_answer
	_extra[0] = start.x
	_extra[1] = start.y
	_extra[2] = start.z
	_extra[3] = wish.x
	_extra[4] = wish.y
	_extra[5] = wish.z
	_extra[6] = since_ladder
	_extra[7] = delta
	var tun := motor._native_tun_now()
	if tun.is_empty():
		motor._tun_full_cache = PackedFloat64Array()
		tun = motor._build_tick_tun()
	tun = motor._native_full_tun(tun)
	var held := motor.body as GSFpsHullBody
	var hulls := _no_hulls
	var body: Object = null
	if held == null:
		body = motor.body.native_batch(_meta, 0, 0)
	elif held.inner != null:
		held._sync()
		# As the body itself picks it: the boxes already sent this tick, the shared hull world, or this body's own list.
		var gathered := held._in_tick and held._gathered
		var mode := 2 if held._in_tick and held._sent else (3 if held.hull_world != null and not gathered else 1)
		if mode == 1:
			hulls = held._hull_list()
		body = held.inner.native_batch(_meta, 0, mode)
	if body == null:
		return no_answer
	var out: PackedFloat64Array = _native.visit(body, _meta, hulls, state._f, tun, _extra)
	if out.is_empty() and held != null and _meta[0] == 3:
		# The shared hull world could not be read from here: the same boxes as a list.
		body = held.inner.native_batch(_meta, 0, 1)
		out = _native.visit(body, _meta, held._hull_list(), state._f, tun, _extra)
	if out.is_empty():
		return out
	if held != null:
		held._sent = held._in_tick
	if int(out[0]) & CHANGED:
		state.position = Vector3(out[3], out[4], out[5])
		state.velocity = Vector3(out[6], out[7], out[8])
		state.mode = int(out[9])
	motor.stuck_ticks += int(out[2])
	return out

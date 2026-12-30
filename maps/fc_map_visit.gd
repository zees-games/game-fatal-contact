extends RefCounted

## What a map's volumes do to one player after the motor moved them: pushes, gravity volumes, conveyors, the ladder and swim
## mode choice and the pit the feet are in. One `GSSimMapPlaces.run` call a tick; the many-player server turn runs the same
## Rust over its own rows (`fc_roster_turn.gd`). A gs-sim without the class leaves the volumes off and says so once.

const FcNativePhases := preload("../game/fc_native_phases.gd")

const NATIVE := &"GSSimMapPlaces"

## Where the pit's index is in [method visit]'s answer; -1 = in none.
const PIT := 1

## What [method visit] answers when nothing could run. Never written to.
static var no_answer := PackedFloat64Array()

static var _warned: bool = false

var _native: Object = null
var _on: bool = false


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
# native-twin: GSSimMapPlaces.run
func visit(motor: GSFpsMotor, state: GSFpsState, start: Vector3, wish: Vector3, since_ladder: int, delta: float) -> PackedFloat64Array:
	if not _on:
		return no_answer
	return _native.run(motor, state, start, wish, since_ladder, delta)

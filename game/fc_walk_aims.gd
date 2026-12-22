extends RefCounted
## What a busy weapon's context reads off its holder (cvar sv_native_walk_context, docs/native-server-tick.md): aim, muzzle,
## speeds and posture of a tick's quiet players from one [code]GSSimPlayerState.walk_aims[/code] call over the motor's columns.

## `GSSimPlayerState`'s level with `walk_aims`, its vectors a player, and its AIM flags.
const STATE_API := 13
const WIDTH := 3
const AIRBORNE := 1
const CROUCHED := 2
const SLIDING := 4
const WALL_RUNNING := 8

## cvar sv_native_walk_context: 1 takes them from gs-sim, 0 has each player work them out in script.
static var enabled := true
## Contexts filled from an answer, for the parity suite.
static var used: int = 0
## The last answer, [constant WIDTH] vectors a player asked: aim, muzzle, then speed over ground, strafe and flags.
static var out := PackedVector3Array()
static var _motors: GSFpsMotorBatch = null
static var _runs: int = -1
static var _rows := PackedInt32Array()
static var _pitches := PackedFloat64Array()


## Starts a tick's ask over the answers [param motors] has now.
static func begin(motors: GSFpsMotorBatch) -> void:
	_motors = motors
	_rows.clear()
	_pitches.clear()


## Asks for roster row [param row] looking up [param pitch] degrees; where its vectors will start in [member out].
static func ask(row: int, pitch: float) -> int:
	var at := _rows.size() * WIDTH
	var _r := _rows.append(row)
	var _p := _pitches.append(pitch)
	return at


## Answers what was asked, for eyes [param eye] metres over the feet.
static func run(state: Object, eye: float) -> void:
	_runs = -1
	if _rows.is_empty():
		return
	out = state.walk_aims(_rows, _pitches, eye)
	if out.size() == _rows.size() * WIDTH:
		_runs = _motors.runs


## Whether the answers still hold: a row the motor batch ran again since may have other columns.
static func hold() -> bool:
	return enabled and _motors != null and _motors.runs == _runs

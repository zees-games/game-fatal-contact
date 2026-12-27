extends GSFpsMoveMode

const FcBspMap := preload("fc_bsp_map.gd")
const FcNativePhases := preload("../game/fc_native_phases.gd")

## Climbing a ladder the way the competitive shooters these maps were built for climb one,
## on the ladder volumes an imported map carries (world brushes with ladder contents).
##
## [b]A copy of game-airdrift's `AirdriftLadderMode`, in metres[/b], for the reason
## `fc_map_mechanics.gd` gives: a game cannot name another game's script, and a
## delivered pack cannot resolve a `class_name`. Not in gs-player-controller either,
## deliberately: a ladder the way this genre climbs one is the genre's.
##
## [b]What a ladder is in those games:[/b] a thin invisible brush against a wall. A player
## whose hull touches it, and who is pushing into it or is off the ground, is ON it: no
## gravity, forward climbs toward where they are looking (look up and press forward to go
## up, look down to go down), strafe moves along the wall, jump lets go and pushes off it.
## Speed is the climb speed, 200 units a second, whatever the run speed is.
##
## Data, not an area, for [GSFpsSwimMode]'s reason: a box list gives a client replaying
## prediction the same answer the server had. gs-sim runs both halves: the map visit puts a
## player on (`fc_map_visit.gd`, the server's turn in `fc_roster_turn.gd`), and the motor's own
## tick climbs and takes them off, from the numbers [method _native_tail] sends.
##
## [b]One difference from Airdrift:[/b] the jump-off grace is counted on [member now], the
## game's tick, which `FcPlayer` writes before every simulated tick, rather than on
## `GSFpsState.tick`. That counter is not replicated, so after a rewind a client's copy
## keeps counting from its newest tick and a replayed tick would read a different gap from
## the one the server read. The game's tick is the same number on a replay as the first
## time round.

## The ladder boxes, world space, metres.
var volumes: Array[AABB] = []

var climb_speed: float = 200.0 * FcBspMap.METRES_PER_UNIT

## Speed along the ground toward the ladder that counts as walking into it.
const GRAB_SPEED := 10.0 * FcBspMap.METRES_PER_UNIT

## Speed a jump pushes a climber off the ladder, away from it.
var jump_off_speed: float = 270.0 * FcBspMap.METRES_PER_UNIT

## How far past the hull a ladder still counts as touched.
var reach: float = 2.0 * FcBspMap.METRES_PER_UNIT

## Ticks after a jump off during which the ladder does not take the player back.
const JUMP_OFF_GRACE_TICKS := 32

## The game's tick, written by the player before each simulated tick. See the class note.
var now: int = 0

## The tick a climber last jumped off. One per player: every player has their own mode.
var _jumped_off_tick: int = -1000


func _name() -> StringName:
	return &"ladder"


func _uses_crouch() -> bool:
	return false


## Horizontal direction the player is commanding this tick, set by the caller before the move.
var wish := Vector3.ZERO


## gs-sim's ladder test, one for every player; null when the library has none.
static var _places: Object = null
static var _places_asked := false


## Once a tick after the move, for a ladder script of a map's or mod's own: it puts the player on itself. This mode is
## grabbed in gs-sim, which reads [member wish], [member now] and [member _jumped_off_tick].
# hot-script: hook a ladder script of its own overrides it; nothing here
func update(_motor: GSFpsMotor, _state: GSFpsState) -> void:
	pass


## The climb as gs-sim's motor tick runs it ([method GSFpsLadderMode.write_native_tail]); none for a script of its own, whose
## tick may differ. The jump-off tick is stamped here, where the tick that lets go is sent.
func _native_tail(state: GSFpsState, command: GSFpsCommand, motor: GSFpsMotor, out: PackedFloat64Array, at: int) -> bool:
	if (get_script() as Script).get_base_script() != GSFpsMoveMode:
		return false
	var t := motor.tunables
	var height := t.height_at(state.crouch_fraction)
	if not GSFpsLadderMode.write_native_tail(out, at, mode_id, climb_speed, jump_off_speed, reach, 1.0, true,
			t.radius, height, state.pitch, volumes):
		return false
	if command != null and command.is_pressed(GSFpsCommand.BUTTON_JUMP):
		if not _places_asked:
			_ask_places()
		if _places != null and _places.ladder_touched(out, at, state.position):  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
			_jumped_off_tick = now
	return true


static func _ask_places() -> void:
	_places_asked = true
	if ClassDB.class_exists(&"GSSimMapPlaces") and ClassDB.class_has_method(&"GSSimMapPlaces", &"ladder_touched"):
		_places = ClassDB.instantiate(&"GSSimMapPlaces")
	else:
		FcNativePhases.warn_off("the wait after a jump off a ladder", "GSSimMapPlaces.ladder_touched")


## Only reached when gs-sim cannot run the climb: the player falls off the ladder.
# hot-script: hook the base mode's required override
func _simulate(state: GSFpsState, _command: GSFpsCommand, delta: float, motor: GSFpsMotor) -> void:
	motor.set_mode(state, GSFpsState.Mode.AIR)
	motor.move_and_slide(state, delta)


func describe() -> Dictionary:
	var out := super.describe()
	out["volumes"] = volumes.size()
	return out

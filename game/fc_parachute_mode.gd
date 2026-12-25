extends GSFpsMoveMode

const FcFlagCarry := preload("fc_flag_carry.gd")

## Gliding under a parachute: the gear item [code]parachute[/code]. [method update] opens it (held jump, a fast fall, room
## below) before the tick's move; [method _simulate] is the flight: a slow sink and a little steering toward the move
## keys, until the jump is let go or the feet are down.
##
## Deterministic (state and command only), so a predicting client agrees with the server. Landing out of it emits no
## [code]landed[/code] (that is only from the air mode), so a canopy landing does no fall damage. The flight tick also
## runs in GameSpice Sim ([method _native_tail]); this script is its specification and fallback.

## Sink rate under the canopy, m/s.
var descent_speed: float = 3.6
## How fast an opening canopy takes the fall off, m/s per second.
var brake: float = 26.0
## Speed the move keys steer to, m/s.
var steer_speed: float = 5.5
## How fast the horizontal velocity follows the keys (and bleeds off with none), m/s per second.
var steer_accel: float = 8.0
## Jump must stay held; false keeps the canopy open until the landing.
var require_hold: bool = true
## The fall speed from which held jump opens it, m/s.
var deploy_speed: float = 6.0
## Nothing may be closer than this under the feet to open it, metres.
var deploy_height: float = 3.5


func _name() -> StringName:
	return &"parachute"


func _uses_crouch() -> bool:
	return false


## Once a tick, before the move, for a wearer: opens the canopy.
func update(motor: GSFpsMotor, state: GSFpsState, command: GSFpsCommand) -> void:
	if mode_id < 0 or state.mode != GSFpsState.Mode.AIR or state.velocity.y > -deploy_speed \
			or not command.is_pressed(GSFpsCommand.BUTTON_JUMP):
		return
	if motor.probe(state, state.position, Vector3.DOWN * deploy_height).hit:
		return
	motor.set_mode(state, mode_id)


## Opens the wearers' canopies before any lane of the batched loop reads the tick ([code]simulate_tick[/code] does this
## itself, and the lanes, some wholly in gs-sim, do not call it). Hands [param delta] back.
# hot-script: only the wearers of a parachute, a dictionary empty unless somebody took one
static func open_all(wearers: Dictionary[int, Object], commands: Dictionary, delta: float) -> float:
	for id: int in wearers:
		var wearer: Object = wearers[id]
		var command: GSFpsCommand = commands[id][0] if commands.has(id) else null
		if wearer.health.alive and command != null:
			wearer.chute.update(wearer.controller.motor, wearer.controller.state, command)
	return delta


## Takes back an open canopy's weapon turn once gs-sim armed them: its hands are the script's to keep to the sidearm.
## Hands [param armed] back.
# hot-script: only the wearers of a parachute, a dictionary empty unless somebody took one
static func keep_hands(wearers: Dictionary[int, Object], armed: bool) -> bool:
	for id: int in wearers:
		var wearer: Object = wearers[id]
		if wearer.controller.state.mode == wearer.chute.mode_id:
			wearer.rust_turn = false
	return armed


## The hands under the canopy: the sidearm, or the knife for a player who carries none.
static func filter_command(player, cmd: GSWeaponCommand) -> void:
	var arsenal: GSWeaponArsenal = player.arsenal
	if arsenal == null:
		return
	var owned: Array[int] = []
	owned.append(AwWeaponIds.SLOT_SIDEARM if arsenal.has_slot(AwWeaponIds.SLOT_SIDEARM) else AwWeaponIds.SLOT_MELEE)
	FcFlagCarry.restrict(arsenal, cmd, owned)


# native-twin: GSSimFpsBody.motor_tick
func _simulate(state: GSFpsState, command: GSFpsCommand, delta: float, motor: GSFpsMotor) -> void:
	if require_hold and not command.is_pressed(GSFpsCommand.BUTTON_JUMP):
		motor.set_mode(state, GSFpsState.Mode.AIR)
		motor.move_and_slide(state, delta)
		return

	var basis := GSFpsMotor._view_basis(state.yaw, 0.0)
	var wish := (basis.right * command.move.x + basis.forward * command.move.y).limit_length(1.0) * steer_speed
	var flat := Vector3(state.velocity.x, 0.0, state.velocity.z).move_toward(wish, steer_accel * delta)
	state.velocity = Vector3(flat.x, move_toward(state.velocity.y, -descent_speed, brake * delta), flat.z)
	motor.move_and_slide(state, delta)

	if state.velocity.y <= 0.0:
		motor.categorise_ground(state)
		if not state.is_grounded():
			state.mode = mode_id


## -1 not asked yet, else whether GameSpice Sim's whole tick runs a glide tail ([code]has_glide[/code]).
static var _native_known: int = -1


func _native_tail(
	_state: GSFpsState, _command: GSFpsCommand, _motor: GSFpsMotor, out: PackedFloat64Array, at: int
) -> bool:
	# A mod's subclass may change the flight: it keeps its own script.
	if (get_script() as Script).get_base_script() != GSFpsMoveMode:
		return false
	if _native_known < 0:
		_native_known = 1 if (
			ClassDB.class_exists(&"GSSimFpsBody") and ClassDB.class_has_method(&"GSSimFpsBody", &"has_glide")
		) else 0
	if _native_known == 0:
		return false
	out.resize(at + 7)
	out[at] = 3.0
	out[at + 1] = mode_id
	out[at + 2] = descent_speed
	out[at + 3] = brake
	out[at + 4] = steer_speed
	out[at + 5] = steer_accel
	out[at + 6] = 1.0 if require_hold else 0.0
	return true

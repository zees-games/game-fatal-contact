extends GSFpsMoveMode

## Gliding under a parachute: the gear item [code]parachute[/code]. [method update] opens it (held jump, a fast fall, room
## below) before the tick's move; [method _simulate] is the flight: a slow sink and a little steering toward the move
## keys, until the jump is let go or the feet are down.
##
## Deterministic (state and command only), so a predicting client agrees with the server. Landing out of it emits no
## [code]landed[/code] (that is only from the air mode), so a canopy landing does no fall damage. The opening, the
## hands and the client's canopies are GameSpice Sim's ([method native]), and without it no canopy opens; so is the
## flight in its whole tick ([method _native_tail]), while [method _simulate] serves gs-fps's own motor.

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
## The weapon slot put away on opening, taken out again after the glide; 0 for none.
var held_before: int = 0
## The hand rule as GameSpice Sim reads it (sidearm, melee, fire buttons, next, previous, last); empty for a subclass,
## which keeps its own script.
var native_rule: PackedInt64Array = _stock_rule()

static var _stock_hands := PackedInt64Array([
	AwWeaponIds.SLOT_SIDEARM, AwWeaponIds.SLOT_MELEE,
	GSWeaponCommand.BUTTON_ATTACK | GSWeaponCommand.BUTTON_ALT | GSWeaponCommand.BUTTON_AIM,
	GSWeaponCommand.BUTTON_NEXT, GSWeaponCommand.BUTTON_PREVIOUS, GSWeaponCommand.BUTTON_LAST,
])
static var _native: Object = null
static var _native_asked: bool = false


## GameSpice Sim's [code]GSSimParachute[/code], or null on a library without it.
# hot-script: a cached lookup of the native object
static func native() -> Object:
	if not _native_asked:
		_native_asked = true
		if GSSim.has(&"parachute"):
			_native = ClassDB.instantiate(&"GSSimParachute")
	return _native


func _stock_rule() -> PackedInt64Array:
	if (get_script() as Script).get_base_script() != GSFpsMoveMode:
		return PackedInt64Array()
	return _stock_hands


func _name() -> StringName:
	return &"parachute"


func _uses_crouch() -> bool:
	return false


## Once a tick, before the move, for a wearer: opens the canopy. A subclass may answer for its own.
func update(motor: GSFpsMotor, state: GSFpsState, command: GSFpsCommand) -> void:
	var lib := native()
	if lib != null:
		lib.call(&"open", motor, state, command, self) # perf-lint: allow dynamic_call an optional native class


## Opens the wearers' canopies before any lane of the batched loop reads the tick ([code]simulate_tick[/code] does this
## itself, and the lanes, some wholly in gs-sim, do not call it). Hands [param delta] back.
static func open_all(wearers: Dictionary[int, Object], commands: Dictionary, delta: float) -> float:
	var lib := native()
	if lib == null or wearers.is_empty():
		return delta
	# The library answers the wearers whose chute is a subclass: only those are walked here.
	for id: int in lib.call(&"open_all", wearers, commands): # perf-lint: allow dynamic_call an optional native class
		var wearer: Object = wearers[id]
		var pair: Array = commands.get(id, [])
		var command: GSFpsCommand = pair[0] if not pair.is_empty() else null
		if wearer.health.alive and command != null:
			wearer.chute.update(wearer.controller.motor, wearer.controller.state, command)
	return delta


## Takes back a wearer's weapon turn once gs-sim armed them, while the canopy is open or a weapon is still to be taken
## back out, where the hand rule is the script's: GameSpice Sim's turns apply the stock one themselves. Hands
## [param armed] back.
static func keep_hands(wearers: Dictionary[int, Object], armed: bool, guns: Object) -> bool:
	var lib := native()
	if lib == null or wearers.is_empty():
		return armed
	for id: int in lib.call(&"scripted", wearers): # perf-lint: allow dynamic_call an optional native class
		var wearer: Object = wearers[id]
		if wearer.controller.state.mode == wearer.chute.mode_id or wearer.chute.held_before != 0:
			wearer.rust_turn = false
			guns.script_turn(id)
	return armed


## A wearer's hands, each tick: under the canopy the sidearm, or the knife for a player who carries none, and nothing
## fires until one of them is out. After it, back to the weapon held before.
static func filter_command(player, cmd: GSWeaponCommand) -> void:
	var lib := native()
	if lib == null:
		return
	var chute: Object = player.chute
	var rule: PackedInt64Array = chute.native_rule
	if rule.is_empty():
		# A subclass opens and flies its own way, under the same hand rule.
		chute.native_rule = _stock_hands
	lib.call(&"hands", player, cmd) # perf-lint: allow dynamic_call an optional native class
	chute.native_rule = rule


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

extends RefCounted
## The players call's start of tick over the whole roster in gs-sim (docs/native-server-tick.md):
## [code]GSSimRosterFill[/code] reads each player's objects itself.
## A row whose keys are not idle still runs its input in script, and a player or controller with hooks of its own runs those.

const FcPlayerBody := preload("fc_player_sim.gd")

## Players calls since start whose rows were filled here.
static var calls := 0

## The hooks a player and a controller may define again; one that does keeps its own.
const PLAYER_HOOKS: PackedStringArray = ["pre_head", "pre_apply"]
const CONTROLLER_HOOKS: PackedStringArray = ["apply_command", "previous_position", "has_external_velocity"]
## [code]GSFpsCommand[/code]'s script, whose clean-up gs-sim knows.
const COMMAND: Script = preload("res://addons/gs_player_controller/fp/core/gs_fps_command.gd")

var _native: Object = null


## The native pass, made once. [param keys]: the buttons that always run the input.
func ready(keys: int) -> Object:
	if _native == null:
		_native = ClassDB.instantiate(&"GSSimRosterFill")
		_native.setup(is_plain, COMMAND, GSFpsState.Mode.GROUND, keys)
	return _native


## Lets go of the players the pass holds.
func clear() -> void:
	if _native != null:
		_native.clear()


## Whether [param player] and its controller start a tick as the stock scripts do.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player, FcPlayerBody, PLAYER_HOOKS, "roster fill") \
			and not GSNativeHooks.overridden(player.controller, GSFpsController, CONTROLLER_HOOKS, "roster fill")

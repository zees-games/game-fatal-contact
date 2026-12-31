extends RefCounted
## The players call's start of tick over the whole roster in gs-sim (docs/native-server-tick.md):
## [code]GSSimRosterFill[/code] reads each player's objects itself.
## A row whose keys are not idle still runs its input in script, and a player or controller with hooks of its own runs those.

const FcPlayerBody := preload("fc_player_sim.gd")

## The hooks a player and a controller may define again; one that does keeps its own.
## [code]GSFpsCommand[/code]'s script, whose clean-up gs-sim knows.
const COMMAND: Script = preload("res://addons/gs_player_controller/fp/core/gs_fps_command.gd")

var _native: Object = null


## The native pass, made once. [param keys]: the buttons that always run the input.
func ready(keys: int) -> Object:
	if _native == null:
		_native = ClassDB.instantiate(&"GSSimRosterFill")
		_native.setup(Callable(), COMMAND, GSFpsState.Mode.GROUND, keys)
	return _native


## Lets go of the players the pass holds.
func clear() -> void:
	if _native != null:
		_native.clear()

extends RefCounted
## The players call's start of tick over the whole roster in gs-sim (cvar sv_native_fill, docs/native-server-tick.md):
## [code]GSSimRosterFill[/code] reads each player's objects itself, where FcGame's [code]_pc_fill[/code] walks them in script.
## A row whose keys are not idle still runs its input in script, and a player or controller with hooks of its own runs those.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")

## cvar sv_native_fill: 1 fills the players call's rows in gs-sim, 0 with the script loop (the fallback).
static var enabled := true
## Players calls since start whose rows were filled here.
static var calls := 0

## The hooks a player and a controller may define again; one that does keeps its own.
const PLAYER_HOOKS: PackedStringArray = ["pre_head", "pre_apply"]
const CONTROLLER_HOOKS: PackedStringArray = ["apply_command", "previous_position", "has_external_velocity"]
## [code]GSFpsCommand[/code]'s script, whose clean-up gs-sim knows.
const COMMAND: Script = preload("res://addons/gs_player_controller/fp/core/gs_fps_command.gd")

var _native: Object = null
var _missing := false


## The native pass, or null when it is off or gs-sim lacks it. [param keys]: the buttons that always run the input.
func ready(keys: int) -> Object:
	if not enabled or _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_fill"):
			_missing = true
			FcNativePhases.warn_lacks("sv_native_fill", "GSSimRosterFill")
			return null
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

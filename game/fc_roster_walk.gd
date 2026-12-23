extends RefCounted
## The roster loops around `GSSimPlayerState.run_walk` in gs-sim (cvar sv_native_walk_roster, docs/native-server-tick.md):
## [code]GSSimRosterWalk[/code] reads the players and stamps them, where [code]FcWalkRows[/code] walks them in script.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")

## cvar sv_native_walk_roster: 1 reads and stamps the roster in gs-sim, 0 with the script loops (the fallback).
static var enabled := true
## Ticks gathered here, and ticks handed back to script.
static var passes: int = 0
static var refused: int = 0

const PLAYER_HOOKS: PackedStringArray = ["head_gate"]

var _native: Object = null
var _missing := false


## The native pass, or null when it is off or gs-sim lacks it.
func ready() -> Object:
	if not enabled or _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_walk"):
			_missing = true
			FcNativePhases.warn_lacks("sv_native_walk_roster", "GSSimRosterWalk")
			return null
		_native = ClassDB.instantiate(&"GSSimRosterWalk")
		_native.setup(is_plain)
	return _native


## Whether [param player] answers its gate as the stock script does.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player, FcPlayerBody, PLAYER_HOOKS, "roster walk")

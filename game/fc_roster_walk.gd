extends RefCounted
## The roster loops around `GSSimPlayerState.run_walk` and `run_lanes` in gs-sim (docs/native-server-tick.md):
## [code]GSSimRosterWalk[/code] reads the players, tells the table and stamps them, for [code]FcWalkRows[/code].

const FcPlayerBody := preload("fc_player_sim.gd")

## Ticks gathered here, and ticks handed back to script.
static var passes: int = 0
static var refused: int = 0


var _native: Object = null
var _missing := false


## The native pass, or null when gs-sim lacks it.
func ready() -> Object:
	if _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_walk") or not ClassDB.class_has_method(&"GSSimRosterWalk", &"tell"):
			_missing = true
			push_error("the server tick needs gs-sim API 214 (GSSimRosterWalk.tell); every turn is walked whole")
			return null
		_native = ClassDB.instantiate(&"GSSimRosterWalk")
		_native.setup(Callable())
		_native.rules(AwWeaponRig.Role.SERVER, GSWeaponCommand.BUTTON_AIM)
	return _native

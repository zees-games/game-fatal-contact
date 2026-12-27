extends RefCounted
## What a run of quiet turns leaves on its players (docs/native-server-tick.md): [code]GSSimRosterLeave[/code] writes the
## players' own objects. It stops at every row it does not know (a player with hooks of its own).

const FcPlayerBody := preload("fc_player_sim.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")
const HULLS := 1
const MECHANICS := 2
## Places in the native call's `tallies`.
const QUIETS := 2
const UNPROTECTED := 3
const SPENT := 4
const FIRSTS := 5

## Rows since start left here, and rows it handed back to script.
static var taken := 0
static var refused := 0

const HEALTH_HOOKS: PackedStringArray = ["is_protected"]

var _native: Object = null
var _delta := -1.0


## The native pass for ticks of [param delta].
func ready(delta: float) -> Object:
	if _native == null:
		_native = ClassDB.instantiate(&"GSSimRosterLeave")
		_native.setup(is_plain, FcPlayerBody.BUTTON_AIM)
	if delta != _delta:
		_delta = delta
		_native.follow(delta, FcVolumePrefilter.SLACK)
	return _native


## Lets go of the players the pass holds.
func clear() -> void:
	if _native != null:
		_native.clear()


## Whether [param player]'s health leaves its quiet turns to gs-sim (no script of its own answers `is_protected`). The muzzle is always asked of its script.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player.health, GSHealth, HEALTH_HOOKS, "roster leave")

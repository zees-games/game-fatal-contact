extends RefCounted
## What a span of settled and quiet turns leaves on its players, in gs-sim (cvar sv_native_leave, docs/native-server-tick.md):
## [code]GSSimRosterLeave[/code] writes the players' own objects, where FcGame's [code]_span_left[/code] walks them in script.
## It stops at every row it does not know (a settled run's first turn, a player with hooks of its own).

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")
const HULLS := 1
const MECHANICS := 2

## cvar sv_native_leave: 1 leaves the span's turns in gs-sim, 0 with the script loop (the fallback).
static var enabled := true
## Rows since start left here, and rows it handed back to script.
static var taken := 0
static var refused := 0

const PLAYER_HOOKS: PackedStringArray = ["settled_again", "quiet_turn"]
const HEALTH_HOOKS: PackedStringArray = ["is_protected"]

var _native: Object = null
var _missing := false
## Whether this gs-sim also takes first quiet turns, sprints, refits and due regeneration.
var follows := false
var _delta := -1.0


## The native pass for ticks of [param delta], or null when it is off or gs-sim lacks it.
func ready(delta: float) -> Object:
	if not enabled or _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_leave"):
			_missing = true
			FcNativePhases.warn_lacks("sv_native_leave", "GSSimRosterLeave")
			return null
		_native = ClassDB.instantiate(&"GSSimRosterLeave")
		_native.setup(is_plain, FcPlayerBody.BUTTON_AIM)
		follows = _native.has_method(&"follow")
	if follows and delta != _delta:
		_delta = delta
		_native.follow(delta, FcVolumePrefilter.SLACK)
	return _native


## Lets go of the players the pass holds.
func clear() -> void:
	if _native != null:
		_native.clear()


## Whether [param player] leaves its settled turns as the stock scripts do. The muzzle is always asked of its script.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player, FcPlayerBody, PLAYER_HOOKS, "roster leave") \
			and not GSNativeHooks.overridden(player.health, GSHealth, HEALTH_HOOKS, "roster leave")

extends RefCounted
## The rest of a moving or fighting player's tick after its controller, in gs-sim (cvar sv_native_turn_roster,
## docs/native-server-tick.md): [code]GSSimRosterTurn[/code] does FcGame's [code]_finish_batched_player[/code] for a player whose
## weapon turn gs-sim takes. A turn it does not know it leaves untouched, and the script finishes that player.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")
const FcHullGrid := preload("fc_hull_grid.gd")
const FcNativeVitals := preload("fc_native_vitals.gd")
const FcFlashlight := preload("fc_flashlight.gd")
const FcMap := preload("../maps/fc_map.gd")
const HULLS := 1
const MECHANICS := 2
const ACTS := 4
const VITALS := 8
const LEAN := 16
## Bits of an answer: the turn is taken, someone may have moved, the protection was let go.
const STIRRED := 2
const UNPROTECTED := 4

const PLAYER_HOOKS: PackedStringArray = ["tick_post_head", "_post_head_fast"]
const HEALTH_HOOKS: PackedStringArray = ["is_protected"]

## cvar sv_native_turn_roster: 1 finishes those players in gs-sim, 0 with the script (the fallback).
static var enabled := true
## Turns since start finished here, and those handed back to script.
static var taken := 0
static var refused := 0

var _native: Object = null
var _missing := false


## The native pass for tick [param tick] of [param map], or null when it is off, gs-sim lacks it or the script has to look on.
func ready(tick: int, delta: float, map: FcMap, hulls: Object, anchors: Dictionary) -> Object:
	if not enabled or _missing or hulls == null or FcPlayerBody.head_verify or FcPlayerBody.mechanics_verify:
		return null
	if _native == null:
		if not GSSim.has(&"roster_turn"):
			_missing = true
			FcNativePhases.warn_lacks("sv_native_turn_roster", "GSSimRosterTurn")
			return null
		_native = ClassDB.instantiate(&"GSSimRosterTurn")
		_native.setup(is_plain, FcPlayerBody.BUTTON_AIM, FcFlashlight.BUTTON, FcVolumePrefilter.SLACK)
	var gates := int(FcHullGrid.enabled) * HULLS + int(FcNativeVitals.enabled) * VITALS + int(FcPlayerBody.lean_tick) * LEAN
	if map.mechanics != null:
		gates += MECHANICS + int(map.mechanics.acts()) * ACTS
	var bottom := -INF
	if map.is_imported() and not map.spawns.is_empty():
		bottom = map.bounds.position.y
	_native.begin(tick, delta, gates, bottom, hulls, anchors)
	return _native


## Whether [param player] finishes its tick as the stock scripts do. Its muzzle, hitboxes and flashlight are always asked of
## its own script.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player, FcPlayerBody, PLAYER_HOOKS, "roster turn") \
			and not GSNativeHooks.overridden(player.health, GSHealth, HEALTH_HOOKS, "roster turn")

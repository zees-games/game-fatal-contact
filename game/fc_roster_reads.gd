extends RefCounted
## The short loops over the players around a tick's other passes, in gs-sim (cvar sv_native_roster_reads,
## docs/native-server-tick.md): [code]GSSimRosterReads[/code] where the callers otherwise walk the players in script.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayer := preload("fc_player.gd")

## cvar sv_native_roster_reads: 1 reads the players in gs-sim, 0 with the script loops (the fallback).
static var enabled := true
## Calls answered here since the library was loaded.
static var passes: int = 0

const PLAYER_HOOKS: PackedStringArray = ["head_gate", "use_hull_world", "is_alive"]
## Floats per slot of `GSSimHullWorld.begin`.
const HULL := 6

var _native: Object = null
var _missing := false


## The native reads, or null when they are off or gs-sim lacks them.
func ready() -> Object:
	if not enabled or _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_reads"):
			_missing = true
			FcNativePhases.warn_lacks("sv_native_roster_reads", "GSSimRosterReads")
			return null
		_native = ClassDB.instantiate(&"GSSimRosterReads")
		_native.setup(is_plain)
	passes += 1
	return _native


## Whether [param player] keeps the methods gs-sim answers for; any other has its own called.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player, FcPlayer, PLAYER_HOOKS, "roster reads")


## Files [param roster] in [param world] by roster index and returns the slots `GSSimHullWorld.begin` takes: where each player
## stands, its hull's size, and 1 there | 2 alive | 4 its body gathers from the world. With [param bind] a body does, unless
## [param lagged] and [param lags] (by id; invalid: everybody) says that player is lag-compensated.
func hulls(roster: Array[FcPlayer], ids: PackedInt64Array, world: Object, bind: bool, lagged: bool, lags: Callable) -> PackedFloat64Array:
	var native := ready()
	if native != null:
		return native.hulls(roster, ids, world, bind, lagged, lags)
	var data := PackedFloat64Array()
	data.resize(roster.size() * HULL)
	var lags_known := lags.is_valid()
	for i in range(roster.size()):
		var p := roster[i]
		var o := i * HULL
		var flags := 0
		# The controller and its state read once each (named gets on another object), not per field.
		var ctl: GSFpsController = p.controller if p != null else null
		var st: GSFpsState = ctl.state if ctl != null else null
		if st != null:
			var feet := st.position
			var tunables := ctl.tunables
			data[o] = feet.x
			data[o + 1] = feet.y
			data[o + 2] = feet.z
			data[o + 3] = tunables.radius
			data[o + 4] = tunables.stand_height
			flags = 1 | (2 if p.health.alive else 0)
			var gathers := bind and (not lagged or (lags_known and not bool(lags.call(ids[i]))))
			if p.use_hull_world(world, i, gathers) and gathers:
				flags |= 4
		elif p != null:
			var _off := p.use_hull_world(null, -1, false)
		data[o + 5] = flags
	return data

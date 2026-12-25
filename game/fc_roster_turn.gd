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
const FcPlayerTunables := preload("fc_player_tunables.gd")
const FcLadderMode := preload("../maps/fc_ladder_mode.gd")
const HULLS := 1
const MECHANICS := 2
const ACTS := 4
const VITALS := 8
const LEAN := 16
## Bits of an answer: the turn is taken, someone may have moved, the protection was let go.
const STIRRED := 2
const UNPROTECTED := 4
## Bits of [code]take_headed[/code]'s answer: the player's own [code]_post_head[/code] ran, and it moved the player.
const TAKEN := 1
const HEADED := 8
const CARRIED := 16
## gs-player-controller's level whose batch offers its rows to a run ([code]active[/code]), and the run's words after the batch's own.
const RUN_LEVEL := 81
const TURNS := 5
const STIRS := 6
const LET_GO := 7
const SPENT := 8

const PLAYER_HOOKS: PackedStringArray = ["tick_post_head", "_post_head_fast", "_post_tail", "_post_head", "_run_map_mechanics",
	"_map_volumes_act", "_follow_map_volumes", "_volumes_skip", "fit_hitboxes_to_stance", "fit_hitboxes_to_crouch"]
const HEALTH_HOOKS: PackedStringArray = ["is_protected"]

## cvar sv_native_turn_roster: 1 finishes those players in gs-sim, 0 with the script (the fallback).
static var enabled := true
## Turns since start finished here, and those handed back to script.
static var taken := 0
static var refused := 0
## Those of [member taken] that ran together with their controllers' ends ([method run]).
static var ran := 0
## Those whose body sat the tick out.
static var rested := 0
## Those that ran the player's own head first (near a map volume), taken or handed back.
static var headed := 0
static var _runs := -1
static var _heads := -1
static var _places := -1
static var _rests := -1
## The newest pass, for [method refusals].
static var _newest: WeakRef = null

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
		_newest = weakref(_native)
		_native.setup(is_plain, FcPlayerBody.BUTTON_AIM, FcFlashlight.BUTTON, FcVolumePrefilter.SLACK)
	var gates := int(FcHullGrid.enabled) * HULLS + int(FcNativeVitals.enabled) * VITALS + int(FcPlayerBody.lean_tick) * LEAN
	if map.mechanics != null:
		gates += MECHANICS + int(map.mechanics.acts()) * ACTS
	var bottom := -INF
	if map.is_imported() and not map.spawns.is_empty():
		bottom = map.bounds.position.y
	_native.begin(tick, delta, gates, bottom, hulls, anchors)
	if rests_ready():
		_native.rests(maxf(FcPlayerTunables.avatar_crouch_zone_lift_units, 0.0) * FcPlayerTunables.avatar_unit_metres,
				FcVolumePrefilter.BELOW, FcVolumePrefilter.ABOVE)
	return _native


## Lets a run also take the players near a volume of [param map], moved by its pushes, gravity and conveyors ([param pre],
## [param batch]; [param gravity] is the players'). A map, player or mode with a script of its own keeps the script.
# native-twin: GSSimRosterTurn.places
func reach(map: FcMap, pre: FcVolumePrefilter, batch: GSFpsMotorBatch, gravity: float) -> void:
	if not places_ready():
		return
	var volumes: Object = null
	if FcPlayerBody.mechanics_native and pre.can_mark(map) and pre.on_batch(batch, map, gravity):
		volumes = pre.volumes()
	_native.places(volumes, FcLadderMode, GSFpsSwimMode, FcMap.PIT_BODY, FcVolumePrefilter.SLOP, FcVolumePrefilter.TOP)


## Why the newest pass left turns to the script, "volumes_clear 120" each, most first: refused ones, then ("run: ...") the rows
## a run stopped at. For summaries, never a tick; empty with a gs-sim that does not count them.
static func refusals() -> PackedStringArray:
	var out := PackedStringArray()
	var pass_now: Object = _newest.get_ref() if _newest != null else null
	if pass_now == null or not pass_now.has_method(&"refusals"):
		return out
	var said: Array = pass_now.call(&"refusals")
	for half in said.size():
		var counts: Dictionary = said[half]
		var names: Array = counts.keys()
		names.sort_custom(func(a: String, b: String) -> bool: return int(counts[a]) > int(counts[b]))
		for why: String in names:
			out.append("%s%s %d" % [["", "run: ", "head: "][mini(half, 2)], why, int(counts[why])])
	return out


## The bench's end-of-run line: turns finished in gs-sim and by the script, with the script's reasons.
static func print_bench_end() -> void:
	print("FC_ROSTER_TURN native=%d script=%d headed=%d why=[%s]" % [taken, refused, headed, ", ".join(refusals())])  # check-logging: allow print (bench end line)


## Whether gs-player-controller's batch and gs-sim both have the run of turns ([method run]); without it every turn is a call.
static func runs_ready() -> bool:
	if _runs < 0:
		_runs = int(GSAddonApi.build_level("gs_player_controller") >= RUN_LEVEL and GSSim.has(&"roster_turn")
				and ClassDB.class_has_method(&"GSSimRosterTurn", &"run"))
	return _runs == 1


## Whether gs-sim can take a turn after the player's own head ([code]take_headed[/code]); without it a player near a volume is
## the script's.
static func heads_ready() -> bool:
	if _heads < 0:
		_heads = int(ClassDB.class_has_method(&"GSSimRosterTurn", &"take_headed"))
	return _heads == 1


## Whether gs-sim's run can take a player near a map volume (API 86); without it each is a call to its own head.
static func places_ready() -> bool:
	if _places < 0:
		_places = int(ClassDB.class_has_method(&"GSSimRosterTurn", &"places"))
	return _places == 1


## Whether gs-sim can take the turn of a player whose body sits the tick out (API 93); without it those are the script's.
static func rests_ready() -> bool:
	if _rests < 0:
		_rests = int(ClassDB.class_has_method(&"GSSimRosterTurn", &"take_rest"))
	return _rests == 1


## The controllers' ends and the turns of the players from row [param from] on, in one gs-sim call; empty when it took none.
## It stops at a settled run's row ([param spans]: the batch marks them) and at the script's [param readers].
# native-twin: GSSimRosterTurn.run
func run(ticks: Object, roster: Object, batch: GSFpsMotorBatch, events: GSFpsTickEvents, from: int, spans: bool,
		readers: PackedInt32Array, players: Dictionary, ids: Array[int], pairs: Array) -> PackedInt64Array:
	var marks: PackedByteArray = roster.span_rows if spans else PackedByteArray()
	if not readers.is_empty():
		marks.resize(maxi(marks.size(), ids.size()))
		for i in readers:
			marks[i] = 1
	var said: PackedInt64Array = _native.run(ticks, roster, batch, events, from, marks, players, ids, pairs)
	if said.size() <= SPENT or said[2] == 0:
		return PackedInt64Array()
	taken += said[TURNS]
	ran += said[TURNS]
	return said


## Whether [param player] finishes its tick as the stock scripts do. Its muzzle, hitboxes and flashlight are always asked of
## its own script.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player, FcPlayerBody, PLAYER_HOOKS, "roster turn") \
			and not GSNativeHooks.overridden(player.health, GSHealth, HEALTH_HOOKS, "roster turn")

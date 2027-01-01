extends RefCounted
## The rest of a moving or fighting player's tick after its controller, in gs-sim (
## see docs/native-server-tick.md): [code]GSSimRosterTurn[/code] does what `GSSimFcPlayersCall` runs through `GSSimFcWholeTurn` for a player whose
## weapon turn gs-sim takes. A turn it does not know it leaves untouched, and the script finishes that player.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")
const FcFlashlight := preload("fc_flashlight.gd")
const FcMap := preload("../maps/fc_map.gd")
## Places in the rules of [code]GSSimRosterTurn.modes[/code]: the fall speed a ladder is grabbed at, and the ticks after a jump
## off one during which it is not.
const GRAB_SPEED := 5
const GRAB_GRACE := 6
## Bits of an answer: the turn is taken, someone may have moved, the protection was let go.
const UNPROTECTED := 4
## Bits of [code]take_headed[/code]'s answer: the player's own [code]_post_head[/code] ran, and it moved the player.
const TAKEN := 1
const HEADED := 8
const CARRIED := 16
## gs-player-controller's level whose batch offers its rows to a run ([code]active[/code]), and the run's words after the batch's own.
const RUN_LEVEL := 81
const TURNS := 5
const LET_GO := 7
const SPENT := 8


## Turns since start finished here, and those handed back to script.
static var taken := 0
static var refused := 0
## Those of [member taken] that ran together with their controllers' ends ([code]GSSimRosterTurn.run[/code]).
static var ran := 0
## Those whose body sat the tick out.
static var rested := 0
## Those that ran the player's own head first (near a map volume), taken or handed back.
static var headed := 0
## The newest pass, for [method refusals].
static var _runs := -1
static var _newest: int = 0

var _native: Object = null
var _missing := false
## The volumes [method _tell_modes] last told of: the prefilter's build and the players' gravity.
var _modes_build := -1
var _modes_gravity := NAN


## The native pass, made once for `GSSimFcPlayersCall`, which begins it each tick; null when gs-sim lacks it.
func make_native() -> Object:
	if not GSSim.has(&"roster_turn"):
		_missing = true
		FcNativePhases.warn_off("players' turns in one run", "GSSimRosterTurn")
		return null
	_native = ClassDB.instantiate(&"GSSimRosterTurn")
	_newest = _native.get_instance_id()
	_native.setup(Callable(), FcPlayerBody.BUTTON_AIM, FcFlashlight.BUTTON, FcVolumePrefilter.SLACK)
	return _native


## Tells gs-sim's run of [param map]'s ladders and water, as the modes of [param any] have them; a ladder or swim mode with a
## script of its own takes them back, and those players stay the script's.
# hot-script: once a map, never in a tick
# native-twin: GSSimRosterTurn.modes
func _tell_modes(map: FcMap, any: FcPlayerBody, gravity: float) -> void:
	GSSimVolumes.tell_modes_fc(_native, map, any, gravity)


## Why the newest pass left turns to the script, "volumes_clear 120" each, most first: refused ones, then ("run: ...") the rows
## a run stopped at. For summaries, never a tick; empty with a gs-sim that does not count them.
static func refusals() -> PackedStringArray:
	var out := PackedStringArray()
	var pass_now: Object = instance_from_id(_newest) if is_instance_id_valid(_newest) else null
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


## Whether gs-player-controller's batch has the run of turns ([code]GSSimRosterTurn.run[/code]); without it every turn is a call.
# hot-script: rules asked once. Per-tick work here: WRITE IT IN RUST.
static func runs_ready() -> bool:
	if _runs < 0:
		_runs = int(GSAddonApi.build_level("gs_player_controller") >= RUN_LEVEL)
	return _runs == 1

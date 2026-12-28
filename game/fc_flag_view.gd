extends Node3D

## Draws capture the flag's flags: a pole with a banner and a faint light in the team's colour, on its stand, on the floor where it was dropped, or in the carrier's hand ([code]fc_flag_carry.gd[/code]). Over each one a small see-through flag icon in the team's colour with its distance ("19.4m"), like Halo's CTF marker (`fc_ctf_indicator`, `fc_ctf_indicator_seethrough`, both on by default; no beam, no "RED FLAG" text). Built by [FcObjectives] when the game draws anything (not headless); it reads [GSObjectiveCtf] every frame, so a rebuilt layout (new map, new match) needs no wiring. gs-sim builds and places the markers ([code]GSSimFlagView[/code]).

const FcGame := preload("fc_game.gd")
const FcFlagCarry := preload("fc_flag_carry.gd")
const FcLoadTimeline := preload("fc_load_timeline.gd")
const FcPaths := preload("fc_paths.gd")

## This script, to tell whether a subclass replaces [method _mark].
const _SELF_PATH := "res://game/fc_flag_view.gd"

var game: FcGame = null
var ctf: GSObjectiveCtf = null

## gs-sim's flag markers: they build and place every flag each frame (null without the library: no flag is drawn).
var _markers: RefCounted = ClassDB.instantiate(&"GSSimFlagView")
## Whether a subclass draws its own marks over the flags in [method _mark].
var _own_marks := false


func _init() -> void:
	var stock := load(FcPaths.rebase(_SELF_PATH)) as Script
	_own_marks = GSNativeHooks.overridden(self, stock, PackedStringArray(["_mark"]), "flag markers")


## Builds one hidden flag under [param host] (behind a loading cover) a part a frame, so a CTF map's first frame
## compiles none of its materials. A second call, or a headless process, does nothing.
# native-twin: GSSimFlagWarm.start
static func warm(host: Node) -> void:
	if not GSPlatform.is_headless() and ClassDB.class_exists(&"GSSimFlagWarm"):
		await ClassDB.class_call_static(&"GSSimFlagWarm", &"start", host, FcLoadTimeline.mark)


## The name of a team's flag.
# native-twin: GSSimFlagView.name_of
static func name_of(team: int) -> String:
	return ClassDB.class_call_static(&"GSSimFlagView", &"name_of", team)


## The colour of a team's flag.
# native-twin: GSSimFlagView.color_of
static func color_of(team: int) -> Color:
	return ClassDB.class_call_static(&"GSSimFlagView", &"color_of", team)


## "19.4m": one decimal, metres (a Godot unit is a metre).
# native-twin: GSSimFlagView.distance_text
static func distance_text(metres: float) -> String:
	return ClassDB.class_call_static(&"GSSimFlagView", &"distance_text", metres)


## How many flags are drawn right now.
# native-twin: GSSimFlagView.drawn_count
func drawn_count() -> int:
	return _markers.drawn_count() if _markers != null else 0


# native-twin: GSSimFlagView.refresh
func _process(_delta: float) -> void:
	refresh()


## Where [param team]'s flag is drawn; INF when it is not.
# native-twin: GSSimFlagView.view_position
func view_position(team: int) -> Vector3:
	return _markers.view_position(team) if _markers != null else Vector3(INF, INF, INF)


## Brings the drawn flags in line with the mode: one per flag, placed by its state.
# native-twin: GSSimFlagView.refresh
func refresh() -> void:
	if _markers != null:
		_markers.refresh(self, get_process_delta_time(), FcFlagCarry.left_handed)


## Override to draw your own mark over [param team]'s flag; gs-sim then leaves [param _icon] and [param _dist] alone.
# hot-script: hook called once a flag each frame only when a subclass replaces it.
func _mark(_team: int, _icon: Sprite3D, _dist: Label3D) -> void:
	pass

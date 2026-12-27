extends RefCounted

## The killcam's rows of every body in one gs-sim call ([code]GSSimKillcamRows[/code]), for [code]GSKillcamHost.rows_fn[/code].
## [method FcKillcamBodies.state_of] stays the specification, and records each player this leaves: a subclass of [FcPlayer],
## a body [code]present()[/code] has not placed yet, one whose marks are not made.

const KillPov := preload("fc_kill_pov.gd")
const FcPlayer := preload("fc_player.gd")
const FcPlayerState := preload("fc_player_state.gd")
const FcWeaponIcons := preload("fc_weapon_icons.gd")
const CLASS := &"GSSimKillcamRows"
## The class's layout level this file is written for.
const API := 1
## The skeleton poses' recorder; [method FcKillcamBodies.read_pose] and [method FcKillcamBodies.pose_unchanged] are its
## specification, and record each player it leaves: a subclass of [FcPlayer] or of [GSHumanoidFigure].
const POSES_CLASS := &"GSSimKillcamPoses"
const POSES_API := 1

## cvar [code]cl_killcam_native[/code] (default on): off, the script reads every body.
static var enabled := true

static var _checked := false
static var _rows: Object = null
static var _poses_checked := false
static var _poses: Object = null


## Whether this install's library records rows.
static func available() -> bool:
	if not _checked:
		_checked = true
		if ClassDB.class_exists(CLASS) and ClassDB.class_get_integer_constant(CLASS, &"API") == API \
				and GSKillViewRing.AUX == KillPov.SIZE:
			_rows = ClassDB.instantiate(CLASS)
			_rows.call(&"setup", FcPlayer, [GSFpsController, FcPlayerState.HeadlessController], GSFpsMotor, GSFpsTunables,
				GSWeaponArsenal, GSFpsState.Mode.GROUND)
	return _rows != null


## [code]GSKillcamHost.rows_fn[/code]: the places left for the script.
static func record(players: Array, ids: Array, shot: Dictionary) -> PackedInt32Array:
	if enabled and available():
		return _rows.call(&"record", players, ids, shot)
	return PackedInt32Array(range(players.size()))


## Whether this install's library says why it left a player (gs-sim level 113).
static func tells_refusals() -> bool:
	return available() and _rows.has_method(&"refusals")


## Players [method record] left for the script since the start, by reason: a count that keeps growing is a body the
## script records every time.
static func refusals() -> Dictionary:
	return _rows.call(&"refusals") if tells_refusals() else {}


## Whether this install's library records skeleton poses.
static func poses_available() -> bool:
	if not _poses_checked:
		_poses_checked = true
		if ClassDB.class_exists(POSES_CLASS) and ClassDB.class_get_integer_constant(POSES_CLASS, &"API") == POSES_API:
			_poses = ClassDB.instantiate(POSES_CLASS)
			_poses.call(&"setup", FcPlayer, GSHumanoidFigure, GSHumanoidFigure.Hold.GUN, GSHumanoidOwnView.THIRD,
				GSHumanoidClips.DEATH, minf(GSHumanoidFigure.ANIM_FAR, GSHumanoidFigure.SUPPORT_RANGE))
	return _poses != null


## How many of [param last]'s poses were kept, then the places left for the script. [param read_at] is player instance id ->
## the process frame of his last read, shared with the script; [param keep] off reads every body.
static func record_poses(players: Array, ids: Array, last: Dictionary, held: Dictionary, read_at: Dictionary, keep: bool) -> PackedInt32Array:
	if enabled and GSHumanoidPoseRecord.native and poses_available():
		return _poses.call(&"record", players, ids, last, held, read_at, keep)
	var left := PackedInt32Array([0])
	left.append_array(PackedInt32Array(range(players.size())))
	return left


## Whether this install's library draws a replayed frame's bodies (gs-sim level 164); asked once, when the host is set up.
static func draws_replays() -> bool:
	return poses_available() and _poses.has_method(&"draw")


## [code]GSKillcamHost.draw_fn[/code]; [param placed] is where [method FcKillcamBodies.place_body] last put each body.
## Set only once [method draws_replays] has said yes, so nothing is looked up again per frame.
static func draw(host: Object, drawn: Dictionary, cull: Array, left: Dictionary, placed: Dictionary) -> int:
	if enabled and GSHumanoidPoseRecord.native and _poses != null:
		return _poses.call(&"draw", host, drawn, cull, [placed, KillPov.weapon_ids(), FcWeaponIcons.shared.sprites], left)
	return -1

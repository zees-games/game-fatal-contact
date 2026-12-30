extends RefCounted

## The levels gs-sim's kill view batch needs, and how many samples it stored; [code]GSSimFcKillviewTick[/code] records them.

const KillPov := preload("fc_kill_pov.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const CHANNEL := "arena.killpov"
const CLASS := &"GSSimKillViewBatch"
## The native track gs_replay's ring hands out.
const TRACK_CLASS := &"GSSimKillViewTrack"
## The class's layout level this file writes for.
const API := 1
## gs-weapon's level with [method GSWeaponArsenal.cooling_lent], the later of the two loans.
const GSW_LEVEL := 83

## Samples gs-sim stored since the start (headless_bot_pull asks whether any were).
static var taken := 0
static var _checked := false
static var _ok := false
static var _loans := false

## Whether the library has the class at this file's level; what is missing is said once.
static func available() -> bool:
	if not _checked:
		_checked = true
		var have: int = ClassDB.class_get_integer_constant(CLASS, &"API") if ClassDB.class_exists(CLASS) else 0
		_ok = have == API and KillPov.SIZE == GSKillViewRing.AUX and ClassDB.class_exists(TRACK_CLASS)
		_loans = GSAddonApi.build_level("gs_weapon") >= GSW_LEVEL
		if not _ok:
			GSLog.warn(CHANNEL, "the kill view needs %s API %d (have %d) and %s; no kill view samples are built" % [CLASS, API, have, TRACK_CLASS])
	return _ok

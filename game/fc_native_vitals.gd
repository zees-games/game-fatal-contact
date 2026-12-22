extends RefCounted
## Health regeneration owned and stepped by gs-sim's resident row (cvar sv_native_vitals, docs/native-server-tick.md): the
## row says which tick the next step is due, and a player who is not due makes no call at its turn.

const FcNativePhases := preload("fc_native_phases.gd")
const CLASS := &"GSSimPlayerState"
## `GSSimPlayerState`'s level with `write_regen`, `regen_at` and `step_regen`.
const STATE_API := 4
## gs-combat's level with `GSHealth.regen_changed` and `regen_to`.
const GSC_LEVEL := 9

## cvar sv_native_vitals: 1 steps the row's health in gs-sim, 0 calls [method GSHealth.tick] every tick. The rows keep
## following the health node either way, so it may change mid-match.
static var enabled := true
## Steps gs-sim took, for the parity suite.
static var steps: int = 0
static var _checked := false
static var _ok := false


## Whether gs-sim and gs-combat have what a row's regeneration needs; what is missing is said once.
static func available() -> bool:
	if not _checked:
		_checked = true
		var api: int = ClassDB.class_get_integer_constant(CLASS, &"API") if ClassDB.class_exists(CLASS) else 0
		var level := GSAddonApi.build_level("gs_combat")
		_ok = api >= STATE_API and level >= GSC_LEVEL
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_vitals needs %s API %d (have %d) and gs_combat level %d (have %d); health regenerates in script" % [CLASS, STATE_API, api, GSC_LEVEL, level])
	return _ok

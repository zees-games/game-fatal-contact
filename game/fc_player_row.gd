extends GSSimFcPlayerRow

## One player's row in gs-sim's resident table (`GSSimPlayerState`): team, vitals, heights and held weapon, written on change and
## never copied per tick (GSHealth signals, [signal GSWeaponArsenal.held_changed], the team setter, [method push_vitals]).
## The motor's row joins by [member GSFpsMotor.batch_key]; [FcNativeTick] binds and releases it.

const FcContent := preload("fc_content.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
var _body_config: GDScript = FcPlayerTunables
var _wire_roles: GDScript = FcContent.Roles
const CLASS := &"GSSimPlayerState"
const TICK_CLASS := &"GSSimServerTick"
## `GSSimServerTick`'s level with `state` and `begin_state`.
const TICK_API := 8
## gs-player-controller's level with [member GSFpsMotor.batch_key].
const GSPC_LEVEL := 69
## gs-weapon's level with [signal GSWeaponArsenal.held_changed].
const GSW_LEVEL := 80
## gs-combat's level with [code]GSHealth.protection_changed[/code].
const GSC_GUARD_LEVEL := 11
const COL_TEAM := 0
const COL_EYE_HEIGHT := 6
const COL_AIM_HEIGHT := 7
const COL_WEAPON := 9
## The chest a bot aims at on a 1.8 m body (`FcBotsWorld.CHEST`).
const CHEST := 1.25

static var _checked := false
static var _ok := false

var slot: int = -1
var _table: Object = null
var _health: GSHealth = null
var _arsenal: GSWeaponArsenal = null
var _motor: GSFpsMotor = null
## Written last, so a signal that changed nothing here makes no native call.
var _weapon: int = -1
## The command last written (gs-sim's roster walk writes these four); -2: none yet.
var _buttons: int = -2
var _wanted: int = 0
var _prev: int = -1
var _cool := false
## [code]GSWeaponArsenal.lane_push[/code], bound by name: an older gs-weapon has none and `GSSimRosterWalk` never asks.
var _lane_push := Callable()
## The weapon lane `GSSimRosterWalk.lanes` answered for [member lane_tick] (gs-weapon's LANE_*; -1 ask the script).
var lane: int = -1
var lane_tick: int = -1
## Moves when the weapon's row or the command does.
var hands_rev: int = 0
## [member hands_rev] and the tick of the weapon's last idle tick gs-sim took (`GSSimRosterLeave` writes both).
var _idle_rev: int = -1
var _idle_tick: int = -1
## Whether gs-sim holds this player's regeneration rules and steps it in place of [method GSHealth.tick].
var owns_regen := false
## The first tick a step is due on as the row stands; asked again after every write to it.
var regen_at: int = 0
## Set once by [code]FcWalkRows[/code] when the library and gs-weapon hold what its answers need: the cooling clock is pushed too.
static var resident := false
## Whether the walk's gate must be worked out again before gs-sim may answer this player's turn, and the tunables'
## revision it was worked out for.
var gate_stale := true
var gate_rev: int = -1
## Whether the health node tells this row of its protection.
var guard_linked := false
var _guard_told := false
var _guard_on := false
var _guard_until: int = -1


## Whether gs-sim, gs-player-controller and gs-weapon have what a resident row needs; what is missing is said once.
static func available() -> bool:
	if not _checked:
		_checked = true
		_ok = _build_status()
	return _ok


static func _build_status() -> bool:
	var missing: Array[String] = []
	if not ClassDB.class_exists(CLASS):
		missing.append("class %s" % CLASS)
	else:
		for col: Array in [[&"COL_TEAM", COL_TEAM], [&"COL_EYE_HEIGHT", COL_EYE_HEIGHT], [&"COL_AIM_HEIGHT", COL_AIM_HEIGHT], [&"COL_WEAPON", COL_WEAPON]]:
			var have: int = ClassDB.class_get_integer_constant(CLASS, col[0])
			if have != col[1]:
				missing.append("%s.%s %d (have %d)" % [CLASS, col[0], col[1], have])
	var api: int = ClassDB.class_get_integer_constant(TICK_CLASS, &"API") if ClassDB.class_exists(TICK_CLASS) else 0
	if api < TICK_API:
		missing.append("%s API %d (have %d)" % [TICK_CLASS, TICK_API, api])
	var gspc := GSAddonApi.build_level("gs_player_controller")
	if gspc < GSPC_LEVEL:
		missing.append("gs_player_controller level %d (have %d)" % [GSPC_LEVEL, gspc])
	var gsw := GSAddonApi.build_level("gs_weapon")
	if gsw < GSW_LEVEL:
		missing.append("gs_weapon level %d (have %d)" % [GSW_LEVEL, gsw])
	if not missing.is_empty():
		push_warning("FcPlayerRow: the resident player state needs %s; the script packs the players' rows each tick instead" % ", ".join(missing))  # check-logging: allow push_warning
		return false
	return true


## Whether this row belongs to this body in the resident table.
func is_for(table: Object, health: GSHealth, motor: GSFpsMotor) -> bool:
	return slot >= 0 and _table == table and _health == health and _motor == motor


func bind(table: GSSimPlayerState, id: int, team: int, health: GSHealth, arsenal: GSWeaponArsenal, motor: GSFpsMotor) -> void:
	bind_player(table, id, team, health, arsenal, motor)

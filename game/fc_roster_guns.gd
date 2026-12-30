extends RefCounted
## The roster loops around `GSSimWorld.turns` in gs-sim (docs/native-server-tick.md): [code]GSSimRosterGuns[/code] reads and
## ends the players' weapon turns.

const FcSideLoops := preload("fc_side_loops.gd")

## Flags of [code]look[/code]: a state a script wrote, other sprint rules than the first player's, a weapon its client fired.
const DIRTY := 1
const OTHER_RULES := 2
const FIRED := 4

## Turns ended here since start.
static var ended: int = 0

const HEALTH_HOOKS: PackedStringArray = ["is_protected"]
const ARSENAL_HOOKS: PackedStringArray = ["current_slot"]
## Flags of [code]throwers[/code]: the throwable is up, its last throw's trigger is still down.
const IN_HAND := 1
const LATCHED := 2
## Flags of [code]behind[/code]: alive and written by a script, alive without a motor row, dead.
const WRITTEN := 1
const NO_ROW := 2
const DEAD := 4

## The native loops.
var _native: Object = FcSideLoops.make_native(&"GSSimRosterGuns", &"finish_guarded")


func _init() -> void:
	if _native != null:
		_native.setup(is_plain)


func clear() -> void:
	if _native != null:
		_native.clear()


## Whether [param player] is protected as the stock health has it.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player.health, GSHealth, HEALTH_HOOKS, "roster guns")


## Whether [param arsenal] names its slot as the stock one does.
static func is_stock_arsenal(arsenal: Object) -> bool:
	return not GSNativeHooks.overridden(arsenal, GSWeaponArsenal, ARSENAL_HOOKS, "roster guns")

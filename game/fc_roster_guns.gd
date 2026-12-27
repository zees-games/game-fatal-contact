extends RefCounted
## The roster loops around `GSSimWorld.turns` in gs-sim (cvar sv_native_gun_roster, docs/native-server-tick.md):
## [code]GSSimRosterGuns[/code] reads and ends the players' weapon turns, where [code]fc_rust_weapons.gd[/code] walks them in script.

const FcNativePhases := preload("fc_native_phases.gd")

## Flags of [code]look[/code]: a state a script wrote, other sprint rules than the first player's, a weapon its client fired.
const DIRTY := 1
const OTHER_RULES := 2
const FIRED := 4

## cvar sv_native_gun_roster: 1 walks the roster's weapon turns in gs-sim, 0 with the script loops (the fallback).
static var enabled := true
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

var _native: Object = null
var _missing := false


## The native loops, or null when they are off or gs-sim lacks them.
func ready() -> Object:
	if not enabled or _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_guns"):
			_missing = true
			FcNativePhases.warn_lacks("sv_native_gun_roster", "GSSimRosterGuns")
			return null
		_native = ClassDB.instantiate(&"GSSimRosterGuns")
		_native.setup(is_plain)
	return _native


## [method ready] when this gs-sim also finds the players holding a throwable, else null.
func finds_throwers() -> Object:
	var native := ready()
	return native if native != null and native.has_method(&"throwers_of") else null


## [method ready] when this gs-sim also finds the players a shot cannot meet by their motor row, else null.
func finds_behind() -> Object:
	var native := ready()
	return native if native != null and native.has_method(&"behind") else null


func clear() -> void:
	if _native != null:
		_native.clear()


## Whether [param player] is protected as the stock health has it.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player.health, GSHealth, HEALTH_HOOKS, "roster guns")


## Whether [param arsenal] names its slot as the stock one does.
static func is_stock_arsenal(arsenal: Object) -> bool:
	return not GSNativeHooks.overridden(arsenal, GSWeaponArsenal, ARSENAL_HOOKS, "roster guns")

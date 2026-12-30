@tool
extends "fc_player_state.gd"

const FcWeaponCensus := preload("fc_weapon_census.gd")

## What an idle weapon tick asks this player ([member GSWeaponArsenal.idle_posture] and [code]idle_still[/code]), from
## the same simulated state as the full context. Held here: a callable does not hold it.
var _posture: Object = null


## Cvar [code]fc_post_outcome_fast[/code]: 1 posts an empty weapon outcome (no shots, no spawns) of an unprotected
## player with only its protection bookkeeping, skipping the calls that would find nothing to do (bit for bit:
## [code]headless_post_outcome_parity[/code]); 0 posts every outcome through the full path.
static var post_outcome_fast := true


## Cvar [code]fc_walk_lean[/code]: 1 finishes a settled row on a short path (gs-sim's) and refills one context per
## player for a full weapon tick; 0 walks both the long way. Bit for bit.
static var walk_lean := true
## Cvar [code]fc_walk_eyes[/code]: 1 leaves the eye and the combat's origin of a settled turn alone (only a shot reads them, and
## the full turn it needs writes both first), 0 writes them every turn.
static var eyes_on_shot := true


## Cvar [code]fc_weapon_cooling_row[/code]: 1 ticks a server weapon whose trigger is held inside its cadence (nothing
## fires, nothing else changes) from the posture row like an idle one ([method tick_idle_row], gs-sim's idle step;
## fc-weapons 47, gs-weapon API 59; bit for bit: aw_selftest's cooling parity); 0 builds the full context each time.
static var weapon_cooling_row := true
static var cooling_lane := GSAddonApi.build_level("fc_weapons") >= 47
## Whether the rig has [code]simulate_empty[/code] (fc-weapons 60), which [method tick_weapons] asks first; cvar
## [code]fc_weapon_empty_hands[/code] (the rig's own flag) turns it off.
static var empty_lane := GSAddonApi.build_level("fc_weapons") >= 60


## Loading it is what turns gs-weapon's native reloads, use clocks and wide lanes on.
const FcArsenalSwitches := preload("fc_arsenal_switches.gd")


## Whether this tick's weapon only cools ([member weapon_cooling_row]); set by [method tick_post_head].
var _cool_now := false


## Set by [method tick_post_head] when the map's mechanics, a ladder, water or a teleport may have moved the state
## after the motor: the batched loop then reads the post columns from the state, not the batch's answer.
var _post_moved := false


## Whether this tick's weapons would idle ([method tick_post_head]), and the muzzle it read, for [method tick_weapons].
var _idle_now := false
var _muzzle := Vector3.ZERO


## The tick the weapons are being simulated for, read by gs-sim's [code]GSSimFcPosture[/code] (the flinch counts from it).
var _posture_tick: int = 0

@tool
extends "fc_game_idle.gd"

## The batched loop's per-player command input (weapon drop, knife, activity, surf ride) and the countdown's round
## freeze; split out of fc_game_tick.gd for file size.


## Ticks between two activity notes of one player (`sv_activity_every`; 1 or less = every tick). The idle check only asks for
## a command within `idle_seconds` (180 s), so a note every 8 ticks gives the same answer for a fraction of the cost (pp_note,
## 0.19 ms a tick at 64 bots). Capped at a quarter of the idle threshold, so a short idle time still sees every active player.
var activity_every := 8


## The weapon keys the wiring and the knives act on.
const INPUT_KEYS := GSWeaponCommand.BUTTON_DROP | GSWeaponCommand.BUTTON_USE | GSWeaponCommand.BUTTON_AIM

## Rows whose drop wiring and knife input were both left out (nothing pending, the keys as they were), and rows that ran them.
static var keys_idle := 0
static var keys_ran := 0


## Whether combat is held: the round is waiting to go live with everyone held still (a countdown only exists when its length is above zero), or it is
## over. After a win the scoreboard, the final killcam and the map vote run on the clock, and bots that kept fighting killed the player under the vote
## panel (fc-video-1214-gameplay): the match-end and intermission states always hold every living body still, unarmed and unhurtable.
func round_frozen() -> bool:
	if match_node == null:
		return false
	var state := match_node.state
	if state == GSMatch.State.MATCH_END or state == GSMatch.State.INTERMISSION:
		return true
	return state == GSMatch.State.COUNTDOWN and match_node.rules != null and match_node.rules.freeze_during_countdown

## What a round sets on somebody it holds: the trigger alone, so the hands still switch weapons (gs-sim 306 with
## gs-weapon's `holds_fire`; an older pair can only disable the whole arsenal).
var _trigger_hold: StringName = &"holds_fire" if GSAddonApi.build_level("gs_sim") >= 306 else &"disabled"

func _freeze_for_round(id: int, player: FcPlayer) -> void:
	if _round_frozen_ids.has(id) or GSFpsAdminModifiers.is_frozen(player.controller):
		return
	_round_frozen_ids[id] = player.health.invulnerable
	player.health.invulnerable = true
	player.arsenal.set(_trigger_hold if _trigger_hold in player.arsenal else &"disabled", true)
	var _r := GSFpsAdminModifiers.set_frozen(player.controller, true)

func _release_from_round(id: int, player: FcPlayer) -> void:
	var god: bool = _round_frozen_ids[id]
	_round_frozen_ids.erase(id)
	player.health.invulnerable = god
	player.arsenal.set(_trigger_hold if _trigger_hold in player.arsenal else &"disabled", false)
	var _r := GSFpsAdminModifiers.set_frozen(player.controller, false)

## Holds every living player still, unarmed and unhurtable while [method round_frozen], and
## lets exactly those go afterwards; an admin's own freeze or god mode is left alone.
func _sync_round_freeze() -> void:
	if _tick_walks != null:
		_tick_walks.sync_round_freeze(self)

@tool
extends "fc_game_idle.gd"

## The batched loop's per-player command input (weapon drop, knife, activity, surf ride) and the countdown's round
## freeze; split out of fc_game_tick.gd for file size.


## Ticks between two activity notes of one player (`sv_activity_every`; 1 or less = every tick). The idle check only asks for
## a command within `idle_seconds` (180 s), so a note every 8 ticks gives the same answer for a fraction of the cost (pp_note,
## 0.19 ms a tick at 64 bots). Capped at a quarter of the idle threshold, so a short idle time still sees every active player.
var activity_every := 8

var _activity_tick := -1
var _activity_stride := 1


## [method GSMatch.note_activity] for [param id] (its score key [param key]) on this tick's stride (offset by id, so the notes spread over the ticks).
func _note_activity(id: int, key: String) -> void:
	var stride := _activity_stride_now()
	if stride > 1 and posmod(_tick + id, stride) != 0:
		return
	match_node.note_activity(key, _tick)


## This tick's note stride (the activity column takes it too, so sv_native_activity notes the same ticks).
func _activity_stride_now() -> int:
	if _activity_tick != _tick:
		_activity_tick = _tick
		var config := match_node.config
		var threshold := int(config.idle_seconds * float(config.tick_rate)) if config != null else 0
		_activity_stride = clampi(mini(activity_every, threshold / 4), 1, maxi(activity_every, 1))
	return _activity_stride


## Whether [method FcWeaponDropWiring.input] has nothing to do for [param id] this tick (no drop or use edge, no pending retry, no
## floor weapon to auto-pick), answered from typed fields. False, so the wiring runs,
## whenever any of that differs; `fc_drop_input_fast` 0 always runs the wiring.
func _drop_input_idle(id: int, pair: Array) -> bool:  # perf-lint: allow untyped_array the command pair is a [move, fire] Array of the batch
	if not FcWeaponDropWiring.input_fast or not is_authority or pair.size() < 2:
		return false
	var fire := pair[1] as GSWeaponCommand
	if fire == null or fire.is_pressed(GSWeaponCommand.BUTTON_DROP) or fire.is_pressed(GSWeaponCommand.BUTTON_USE):
		return false
	# Each table holds only the ids it is true for, so all three are empty on most ticks and no player is looked up.
	if (not drop_held.is_empty() and drop_held.has(id)) or (not use_held.is_empty() and use_held.has(id)) \
			or (not use_retry.is_empty() and use_retry.has(id)):
		return false
	var drops := weapon_drops
	if drops != null and weapon_drops_allowed() and drops.rules.auto_pickup and drops.count() > 0:
		return false
	return true


## The weapon keys the wiring and the knives act on.
const INPUT_KEYS := GSWeaponCommand.BUTTON_DROP | GSWeaponCommand.BUTTON_USE | GSWeaponCommand.BUTTON_AIM

## Rows whose drop wiring and knife input were both left out as [method _keys_idle] says, and rows that ran them.
static var keys_idle := 0
static var keys_ran := 0

var _input_knives: GSWeaponKnives = null
var _input_knives_plain := true


## Whether neither the drop wiring nor the knives have anything to do for [param player]: its last full run left nothing
## pending with every key up ([member FcPlayer.input_idle]) or only aim down ([member FcPlayer.input_held]), the keys are the same now, and no floor weapon waits.
## A knife layer with its own script is always asked; `fc_drop_input_fast` 0 always runs both.
func _keys_idle(player: FcPlayer, fire: GSWeaponCommand) -> bool:
	if fire == null:
		return false
	var held: int = fire.buttons & INPUT_KEYS
	return _keys_rest() and (player.input_idle if held == 0 else player.input_held == held)


## [method _keys_idle]'s part that is the same for every player: the stock knives, and no floor weapon to pick up.
func _keys_rest() -> bool:
	if not FcWeaponDropWiring.input_fast or not is_authority:
		return false
	if knives != _input_knives:
		_input_knives = knives
		_input_knives_plain = knives == null or knives.get_script() == GSWeaponKnives
	if not _input_knives_plain:
		return false
	var drops := weapon_drops
	return drops == null or drops.count() == 0 or not drops.rules.auto_pickup or not weapon_drops_allowed()


## A player's command input before its controller ticks (weapon drop, knife, activity note, surf ride), with
## [code]pp_*[/code] laps from [param t_fine]: the command pair as it came (no new two-item array per player per tick),
## or empty when the move or fire command is null.
func _batched_input(id: int, player: FcPlayer, pair: Array, knife_charge: bool, surfing: bool, t_fine: int) -> Array:
	var t_lap := t_fine
	# The pp_* laps are skipped outside a recording (FcFrameProbe.lap answers 0 there and does nothing): four static calls less per player per tick.
	var fine := FcFrameProbe.fine
	var move: GSFpsCommand = pair[0] if pair.size() > 0 else GSFpsCommand.new()
	var fire: GSWeaponCommand = pair[1] if pair.size() > 1 else GSWeaponCommand.new()
	if pair.size() > 1 and _keys_idle(player, fire):
		keys_idle += 1
	else:
		keys_ran += 1
		# Read before the knives, which clear the aim key they take.
		var held: int = fire.buttons & INPUT_KEYS if fire != null else -1
		if not _drop_input_idle(id, pair):
			FcWeaponDropWiring.input(self, id, player, pair)
		if fine:
			t_lap = FcFrameProbe.lap(&"pp_drop", t_lap)
		if knives != null:
			knives.input(id, player, fire)
			player.windup = knives.call(&"charge_of", id) if knife_charge else -1.0
		if fine:
			t_lap = FcFrameProbe.lap(&"pp_knife", t_lap)
		var rests: bool = player.windup < 0.0 and not use_retry.has(id)
		player.input_idle = rests and held == 0
		player.input_held = held if rests and held == GSWeaponCommand.BUTTON_AIM else 0
	if move == null or fire == null:
		return []
	# With the column on (sv_native_activity), the whole roster is noted in one call after the loop's first pass;
	# otherwise each player is noted on its sv_activity_every stride.
	if not _activity.active:
		_note_activity(id, player.score_key if player.player_id == id else str(id))
	if fine:
		t_lap = FcFrameProbe.lap(&"pp_note", t_lap)
	if surfing:
		surf_rides.before_synced(id, player)
	elif not FcPlayer.lean_tick and surf_rides != null:
		surf_rides.before(id, player)
	if fine:
		FcFrameProbe.lap(&"pp_surf", t_lap)
	return pair if pair.size() == 2 else [move, fire]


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

## The players [method _sync_round_freeze] looks at: gs-sim names those whose hold must change (`sv_native_round_freeze`), else everybody.
func _freeze_moves(want: bool) -> Variant:
	var table: Object = state_table() if FcSideLoops.round_freeze else null
	if table == null or not table.has_method(&"hold_moves"):  # perf-lint: allow dynamic_call older gs-sim has no hold_moves; only while frozen or releasing
		return player_ids()
	return table.call(&"hold_moves", PackedInt64Array(_round_frozen_ids.keys()), want)  # perf-lint: allow dynamic_call,alloc the same older gs-sim; only the few held


## Holds every living player still, unarmed and unhurtable while [method round_frozen], and
## lets exactly those go afterwards; an admin's own freeze or god mode is left alone.
func _sync_round_freeze() -> void:
	var want := round_frozen()
	_round_frozen_want = want
	if not want and _round_frozen_ids.is_empty():
		return
	for id: int in _freeze_moves(want):
		var player: FcPlayer = _players.get(id)
		if player == null:
			continue
		if want and player.health.alive:
			_freeze_for_round(id, player)
		elif _round_frozen_ids.has(id):
			_release_from_round(id, player)


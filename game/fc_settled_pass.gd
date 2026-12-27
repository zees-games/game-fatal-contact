extends RefCounted
## Settled players' turns (cvar sv_native_settled, docs/native-server-tick.md): one [code]GSSimPlayerState.run_settled[/code]
## call answers the roster and [method take] writes what a turn leaves (headless_settled_parity).
## With sv_native_turns it also answers players quiet in all but the weapon ([method quiet]).

const FcOwnTick := preload("fc_own_tick.gd")
const FcFlashlight := preload("fc_flashlight.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcNativeVitals := preload("fc_native_vitals.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const FcSpreadPass := preload("fc_spread_pass.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")
const FcGrenadeCook := preload("fc_grenade_cook.gd")
## `GSSimPlayerState`'s level with `run_settled`.
const STATE_API := 6
## The level with `run_turns`.
const TURNS_API := 7
## Floats per row in and out (gs_sim_players::settled IN and OUT).
const IN := 3
const OUT := 5
## Metres above the fall-out height a settled player's feet stay: at the edge itself the script's own test decides.
const FLOOR_MARGIN := 0.01

## cvar sv_native_settled: 1 takes settled turns from gs-sim's answer, 0 walks every player's whole turn.
static var enabled := true
## cvar sv_native_turns: 1 also takes the body's half of a turn from that answer when the weapon is busy, 0 walks it in script.
static var turns_enabled := true
static var _checked := false
static var _ok := false
static var _turns_ok := false
## Quiet turns taken, for the parity suite.
static var quiets: int = 0
## Turns taken, for the parity suite.
static var turns: int = 0

## False once a turn of this tick may have reached other players: the later settled ones are asked again.
var clean := true
## Each ask's hull slot ([code]GSSimServerTick.walk_span[/code]'s [code]hulls[/code]).
var hulls := PackedInt64Array()
var _rows := PackedFloat64Array()
var _asked: Array[FcPlayerBody] = []
var _out := PackedFloat64Array()
## The map last looked at, whether its mechanics act, and its fall-out height with no player's depth taken off.
var _map: FcMap = null
var _acts := false
var _bottom := -INF


static func available() -> bool:
	if not _checked:
		_checked = true
		var api: int = ClassDB.class_get_integer_constant(FcPlayerRow.CLASS, &"API") if ClassDB.class_exists(FcPlayerRow.CLASS) else 0
		_ok = api >= STATE_API
		_turns_ok = api >= TURNS_API
		if _ok and not _turns_ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_turns needs %s API %d (have %d); turns with a busy weapon are walked in script" % [FcPlayerRow.CLASS, TURNS_API, api])
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_settled needs %s API %d (have %d); every player's turn is walked in script" % [FcPlayerRow.CLASS, STATE_API, api])
	return _ok


## What this tick asks gs-sim for, [param lending] as [method run] has it: 1 settled turns, 2 quiet ones, 0 neither.
static func wants(lending: bool) -> int:
	var settles := enabled and lending
	if not ((settles or turns_enabled) and FcNativeVitals.enabled and FcPlayerBody.idle_row_lane and available()) \
			or FcPlayerBody.head_verify or FcPlayerBody.lane_verify:
		return 0
	return int(settles) + (2 if turns_enabled and _turns_ok else 0)


## Takes [param out] ([code]GSSimPlayerState.run_walk[/code], one answer per roster row) in place of [method run]'s answers.
func adopt(out: PackedFloat64Array) -> void:
	clean = true
	_asked.clear()
	hulls.clear()
	_map = null
	_out = out


## Asks gs-sim about this tick's candidates after the lane pass, and marks the settled ones with the tick, and with
## sv_native_turns the quiet ones. [param lending]: the spread pass runs this tick, without which no turn is settled.
func run(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object, lending: bool) -> void:
	clean = true
	_asked.clear()
	hulls.clear()
	_map = null
	var how := wants(lending)
	if how == 0 or ids.is_empty() or _map_acts(players[ids[0]]):
		return
	var settles := (how & 1) != 0
	var turns_on := (how & 2) != 0
	if _rows.size() != ids.size() * IN:
		_rows.resize(ids.size() * IN)
	_rows.fill(-1.0)
	for i in range(ids.size()):
		if rows[i] < 0:
			continue
		var player: FcPlayerBody = players[ids[i]]
		var fire: GSWeaponCommand = pairs[i][1]
		var rested := settles and not player.rust_turn and _weapon_may(player, tick)
		if not (rested or turns_on) or not _body_may(player, fire) or player.head_gate(tick) != 1.0:
			continue
		player._settled_tick = tick if rested else -1
		var b := _asked.size() * IN
		_rows[b] = player.state_row.slot
		_rows[b + 1] = player._head_ratio
		_rows[b + 2] = _bottom - player._fall_out_depth + FLOOR_MARGIN
		_asked.append(player)
		var _h := hulls.append(player.hull_slot)
	if _asked.is_empty():
		return
	_out = rows_of(state.run_turns(_rows, FcVolumePrefilter.SLACK) if turns_on else state.run_settled(_rows, FcVolumePrefilter.SLACK))
	if _out.size() < _asked.size() * OUT:
		for player: FcPlayerBody in _asked:
			player._settled_tick = -1
		_asked.clear()
		hulls.clear()
		return
	var settled := 2.0 if turns_on else 1.0
	for k in range(_asked.size()):
		var player := _asked[k]
		var answer := _out[k * OUT]
		player._settled_at = k * OUT
		if answer != settled:
			player._settled_tick = -1
		if turns_on and answer != 0.0:
			player._quiet_tick = tick


## Whether [param player]'s map has mechanics that act on its players, on which [method _body_may] refuses everybody.
func _map_acts(player: FcPlayerBody) -> bool:
	var map: FcMap = player._map
	return map != null and map.mechanics != null and map.mechanics.acts()


## The rows gs-sim answered, or none when [param answer] is no array. A panic in the native call is caught and answers null: a debug build
## reports it and leaves the function, but a release build reads a null through a typed local and the process dies without a word.
static func rows_of(answer: Variant) -> PackedFloat64Array:
	return answer if answer is PackedFloat64Array else PackedFloat64Array()


## Whether nothing on [param player]'s side needs the whole turn at [param tick] with the command [param fire].
func _may(player: FcPlayerBody, tick: int, fire: GSWeaponCommand) -> bool:
	return _weapon_may(player, tick) and _body_may(player, fire)


## [method _may]'s weapon half: it rests or cools by its due ticks, and nobody watches the rig.
func _weapon_may(player: FcPlayerBody, tick: int) -> bool:
	var row := player.state_row
	return not player._rig_viewed and (row.rests(tick, player.weapons) \
			or (FcSpreadPass._cooling and row.cool_counted(tick) and row.cools(tick, player.weapons)))


## [method _may]'s other half, which only this player's own command and turn change within a tick.
func _body_may(player: FcPlayerBody, fire: GSWeaponCommand) -> bool:
	if not player.state_row.owns_regen or player.flag_one_hand or player.chute_worn or player.nade_latch or FcGrenadeCook.in_hand(player) or player.fire_weapon != 0 or player.late_fire_behind != 0 \
			or not is_nan(player.late_fire_aim.x):
		return false
	# The light switch is as it was, and there is no battery to run down.
	if player._flashlight_held != fire.is_pressed(FcFlashlight.BUTTON):
		return false
	var light := player.flashlight_cfg
	if light != null and (not player.flashlight_ready or light.battery):
		return false
	if player._map == null:
		return false
	if player._map != _map:
		_map = player._map
		_acts = _map.mechanics != null and _map.mechanics.acts()
		_bottom = _map.bounds.position.y if _map.is_imported() and not _map.spawns.is_empty() else -INF
	return not _acts and (_map.mechanics == null or (player.ladder.volumes.is_empty() and player.swim.volumes.is_empty()))


## [param player]'s whole turn after its controller, when [method run] found it settled and that still holds: what
## [code]tick_post_head[/code] and [param spread]'s take leave behind. False changed nothing; the caller walks the turn.
func take(player: FcPlayerBody, tick: int, delta: float, fire: GSWeaponCommand, spread: FcSpreadPass) -> bool:
	player._settled_tick = -1
	var at := player._settled_at
	if Vector3(_out[at + 2], _out[at + 3], _out[at + 4]) != player.controller.state.position or not _holds(player, tick, fire):
		return false
	leave(player, tick, delta, fire, spread)
	return true


## The ask of [param player], when its turn is settled at [param tick] and that still holds but for its motor's answer, which
## [code]GSSimServerTick.walk_span[/code] compares; else -1. Changes nothing.
func ask_of(player: FcPlayerBody, tick: int, fire: GSWeaponCommand) -> int:
	if player._settled_tick != tick or not player.health.alive or not _holds(player, tick, fire):
		return -1
	return player._settled_at / OUT


## The ask of [param player], when its turn is quiet at [param tick] and its weapon tick, idle or cooling with [param fire],
## reaches nobody; else -1. Its motor's answer is [code]GSSimServerTick.walk_turns[/code]'s to compare. Changes nothing.
func quiet_ask_of(player: FcPlayerBody, tick: int, fire: GSWeaponCommand) -> int:
	var row := player.state_row
	if player._quiet_tick != tick or player._volumes_clear_tick != tick or not row.owns_regen or not player.health.alive:
		return -1
	var at := player._settled_at
	if player._tick_start.distance_squared_to(Vector3(_out[at + 2], _out[at + 3], _out[at + 4])) \
			> FcVolumePrefilter.SLACK * FcVolumePrefilter.SLACK:
		return -1
	var lane := row.lane_for(tick, fire)
	if lane == FcPlayerRow.LANE_IDLE or (lane == FcPlayerRow.LANE_COOL \
			and (not player.controller.state.sprinting or player.controller.tunables.sprint_can_shoot)):
		return at / OUT
	return -1


## Whether everything about [param player]'s settled turn still holds on the feet it was answered for.
func _holds(player: FcPlayerBody, tick: int, fire: GSWeaponCommand) -> bool:
	var at := player._settled_at
	if player._volumes_clear_tick != tick or player._tick_start.distance_squared_to(Vector3(_out[at + 2], _out[at + 3], _out[at + 4])) \
			> FcVolumePrefilter.SLACK * FcVolumePrefilter.SLACK:
		return false
	var row := player.state_row
	if not clean and (row.lane_for(tick, fire) < 0 or not _may(player, tick, fire)):
		return false
	var health := player.health
	if health.invulnerable or tick <= health.invulnerable_until_tick:
		return false
	return row.lane != FcPlayerRow.LANE_COOL or not player.controller.state.sprinting or player.controller.tunables.sprint_can_shoot


## What the settled turn of [param player] leaves behind, its motor's answer applied. The caller asked [method _holds].
## [param queued]: gs-sim's walk took it and queued its spread.
func leave(player: FcPlayerBody, tick: int, delta: float, fire: GSWeaponCommand, spread: FcSpreadPass, queued: bool = false) -> void:
	player._settled_tick = -1
	var cool := player.state_row.lane == FcPlayerRow.LANE_COOL
	player.quiet_turn(tick, delta, fire, _out[player._settled_at + 1], true)
	player._idle_now = not cool
	player._cool_now = cool
	if cool:
		FcSpreadPass.cool_ticks += 1
		FcPlayerRow.clock_skips += 1
	if queued:
		spread.put_walked(player, tick)
	else:
		spread.put(player, tick)
	turns += 1


## Whether [method run] found [param player]'s turn quiet up to its weapon and that still holds: then the writes of
## [code]tick_post_head[/code] are made and its lane is taken ([member FcPlayerBody._idle_now], [member FcPlayerBody._cool_now]).
## Another player's turn cannot undo [method _body_may], so it is not asked again; false changed nothing.
func quiet(player: FcPlayerBody, tick: int, delta: float, fire: GSWeaponCommand) -> bool:
	player._quiet_tick = -1
	var at := player._settled_at
	var feet := player.controller.state.position
	if Vector3(_out[at + 2], _out[at + 3], _out[at + 4]) != feet or player._volumes_clear_tick != tick or not player.state_row.owns_regen \
			or player._tick_start.distance_squared_to(feet) > FcVolumePrefilter.SLACK * FcVolumePrefilter.SLACK:
		return false
	player.quiet_turn(tick, delta, fire, _out[at + 1])
	if not player.rust_turn:
		FcOwnTick.native.note_lane(player, tick)
	quiets += 1
	return true

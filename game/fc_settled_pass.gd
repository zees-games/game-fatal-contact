extends RefCounted
## The turns of settled players (cvar sv_native_settled, docs/native-server-tick.md): weapon at rest or cooling with its spread
## state lent, no map volume or fall-out near. One [code]GSSimPlayerState.run_settled[/code] call answers head and lane for the
## roster, and [method take] writes what such a turn leaves behind (bit for bit: headless_settled_parity).

const FcFlashlight := preload("fc_flashlight.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcNativeVitals := preload("fc_native_vitals.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const FcSpreadPass := preload("fc_spread_pass.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")
## `GSSimPlayerState`'s level with `run_settled`.
const STATE_API := 6
## Floats per row in and out (gs_sim_players::settled IN and OUT).
const IN := 3
const OUT := 5
## Metres above the fall-out height a settled player's feet stay: at the edge itself the script's own test decides.
const FLOOR_MARGIN := 0.01

## cvar sv_native_settled: 1 takes settled turns from gs-sim's answer, 0 walks every player's whole turn.
static var enabled := true
static var _checked := false
static var _ok := false
## Turns taken, for the parity suite.
static var turns: int = 0

## False once a turn of this tick may have reached other players: the later settled ones are asked again.
var clean := true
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
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_settled needs %s API %d (have %d); every player's turn is walked in script" % [FcPlayerRow.CLASS, STATE_API, api])
	return _ok


## Asks gs-sim about this tick's candidates after the lane pass, and marks the settled ones with the tick.
func run(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object) -> void:
	clean = true
	_asked.clear()
	_map = null
	if not (enabled and FcNativeVitals.enabled and FcPlayerBody.idle_row_lane and available()) \
			or FcPlayerBody.head_verify or FcPlayerBody.mechanics_verify or FcPlayerBody.lane_verify:
		return
	if _rows.size() != ids.size() * IN:
		_rows.resize(ids.size() * IN)
	_rows.fill(-1.0)
	for i in range(ids.size()):
		if rows[i] < 0:
			continue
		var player: FcPlayerBody = players[ids[i]]
		var fire: GSWeaponCommand = pairs[i][1]
		if not _may(player, tick, fire) or player.head_gate(tick) != 1.0:
			continue
		var b := _asked.size() * IN
		_rows[b] = player.state_row.slot
		_rows[b + 1] = player._head_ratio
		_rows[b + 2] = _bottom - player._fall_out_depth + FLOOR_MARGIN
		_asked.append(player)
	if _asked.is_empty():
		return
	_out = state.run_settled(_rows, FcVolumePrefilter.SLACK)
	for k in range(_asked.size()):
		if _out[k * OUT] == 1.0:
			_asked[k]._settled_tick = tick
			_asked[k]._settled_at = k * OUT


## Whether nothing on [param player]'s side needs the whole turn at [param tick] with the command [param fire].
func _may(player: FcPlayerBody, tick: int, fire: GSWeaponCommand) -> bool:
	var row := player.state_row
	if not row.rests(tick, player.weapons) and not (FcSpreadPass._cooling and row.cool_counted(tick) and row.cools(tick, player.weapons)):
		return false
	if player._rig_viewed or not row.owns_regen or player.flag_one_hand or player.fire_weapon != 0 or player.late_fire_behind != 0 \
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
	var state := player.controller.state
	var feet := state.position
	if Vector3(_out[at + 2], _out[at + 3], _out[at + 4]) != feet or player._volumes_clear_tick != tick \
			or player._tick_start.distance_squared_to(feet) > FcVolumePrefilter.SLACK * FcVolumePrefilter.SLACK:
		return false
	var row := player.state_row
	if not clean and (row.lane_for(tick, fire) < 0 or not _may(player, tick, fire)):
		return false
	var health := player.health
	if health.invulnerable or tick <= health.invulnerable_until_tick:
		return false
	var cool := row.lane == FcPlayerRow.LANE_COOL
	if cool and state.sprinting and not player.controller.tunables.sprint_can_shoot:
		return false
	player.settled_turn(tick, delta, fire, _out[at + 1], cool)
	if cool:
		FcSpreadPass.cool_ticks += 1
		FcPlayerRow.clock_skips += 1
	spread.put(player, tick)
	turns += 1
	return true

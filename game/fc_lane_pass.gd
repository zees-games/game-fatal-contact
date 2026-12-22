extends RefCounted
## Every player's weapon lane (idle, cooling or full tick) in one gs-sim call (cvar sv_native_weapon_lanes,
## docs/native-server-tick.md), from the resident player table (fc_player_row.gd). [code]FcPlayerBody.tick_post_head[/code]
## takes the answer while it still holds and asks the script otherwise.

const FcNativePhases := preload("fc_native_phases.gd")
const FcNativeTick := preload("fc_native_tick.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcPlayerRow := preload("fc_player_row.gd")
## `GSSimPlayerState`'s level with `write_lane`, `write_command` and `run_lanes`.
const STATE_API := 2
## gs-weapon's level with `GSWeaponArsenal.lane_push`.
const GSW_LEVEL := 81

## cvar sv_native_weapon_lanes: 1 asks gs-sim once a tick, 0 leaves every player on the script's two asks.
static var enabled := true
static var _checked := false
static var _ok := false
## Passes run, for the parity suite.
static var passes: int = 0

## The table whose lane rules are set.
var _ruled: Object = null
var _ruled_wide := false
var _asked: Array[FcPlayerRow] = []
var _asked_at := PackedInt32Array()


## Whether [param native_tick]'s table holds this tick's roster (built at [param gen]) and can answer its lanes.
func ready_on(native_tick: FcNativeTick, gen: int) -> bool:
	return enabled and native_tick.state_holds(gen) and GSWeaponBehaviour.idle_gate == 1 and _available()


static func _available() -> bool:
	if not _checked:
		_checked = true
		var api: int = ClassDB.class_get_integer_constant(FcPlayerRow.CLASS, &"API")
		var gsw := GSAddonApi.build_level("gs_weapon")
		_ok = api >= STATE_API and gsw >= GSW_LEVEL
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_weapon_lanes needs GSSimPlayerState API %d (have %d) and gs_weapon level %d (have %d); each player's lane stays in script" % [STATE_API, api, GSW_LEVEL, gsw])
	return _ok


## Sets the lane rules of the table [param state] from [param arsenal], once and again when sv_wide_lanes turns.
func rule(state: Object, arsenal: GSWeaponArsenal) -> void:
	if state != _ruled or _ruled_wide != FcPlayerBody.wide_lanes:
		_ruled = state
		_ruled_wide = FcPlayerBody.wide_lanes
		arsenal.call(&"lane_rules", state)  # perf-lint: allow dynamic_call once per table; an older gs-weapon has no lane_rules


## Answers this tick's rows ([param rows] >= 0, by roster index into [param ids], commands in [param pairs]) and hands
## each player's row its lane.
func run(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object) -> void:
	_asked.clear()
	_asked_at.clear()
	var cooling := FcPlayerBody.weapon_cooling_row and FcPlayerBody.cooling_lane
	for i in range(ids.size()):
		if rows[i] < 0:
			continue
		var player: FcPlayerBody = players[ids[i]]
		var row: FcPlayerRow = player.state_row
		if not player.weapons.is_ready():
			continue
		rule(state, player.arsenal)
		var fire: GSWeaponCommand = pairs[i][1]
		row.push_hands(player.weapons, fire, cooling)
		_asked.append(row)
		var _a := _asked_at.append(i)
	if _asked.is_empty():
		return
	var lanes: PackedInt32Array = state.run_lanes(tick)
	passes += 1
	if lanes.size() != ids.size():
		return
	for k in range(_asked.size()):
		var row := _asked[k]
		row.lane = lanes[_asked_at[k]]
		row.lane_tick = tick

extends RefCounted
## Every player's weapon lane (idle, cooling or full tick) in one gs-sim call (cvar sv_native_weapon_lanes,
## docs/native-server-tick.md), from the resident player table (fc_player_row.gd). [code]FcPlayerBody.tick_post_head[/code]
## takes the answer while it still holds and asks the script otherwise.

const FcNativePhases := preload("fc_native_phases.gd")
const FcNativeTick := preload("fc_native_tick.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const FcRosterWalk := preload("fc_roster_walk.gd")
## `GSSimPlayerState`'s level with `write_lane`, `write_command` and `run_lanes`.
const STATE_API := 2
## gs-weapon's level whose arsenal tells the table of its own changes.
const GSW_LEVEL := 88

## cvar sv_native_weapon_lanes: 1 asks gs-sim once a tick, 0 leaves every player on the script's two asks.
static var enabled := true
static var _checked := false
static var _ok := false
## Passes run, for the parity suite.
static var passes: int = 0

## The roster's reads in gs-sim, shared with [code]FcWalkRows[/code].
var roster := FcRosterWalk.new()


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


## Answers this tick's rows ([param rows] >= 0, by roster index into [param ids], commands in [param pairs]) and hands
## each player's row its lane, all in gs-sim.
func run(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, pairs: Array, state: Object) -> void:
	var native := roster.ready()
	# 1: the host takes the cooling lane; 2: sv_wide_lanes.
	var how := int(FcPlayerBody.weapon_cooling_row and FcPlayerBody.cooling_lane) | int(FcPlayerBody.wide_lanes) << 1
	if native != null and native.lanes(state, players, ids, rows, pairs, tick, how):
		passes += 1

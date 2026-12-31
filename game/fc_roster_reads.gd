extends RefCounted
## The short loops over the players around a tick's other passes, in gs-sim (docs/native-server-tick.md):
## [code]GSSimRosterReads[/code].

const FcPlayer := preload("fc_player.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")

## Calls answered here since the library was loaded.
static var passes: int = 0

const PLAYER_HOOKS: PackedStringArray = ["head_gate", "use_hull_world", "is_alive"]

var _native: Object = null


static var _port_reads: Object = ClassDB.instantiate(&"GSSimFcLate") if ClassDB.class_exists(&"GSSimFcLate") else null

## The native reads.
# native-twin: GSSimFcLate.roster_ready
func ready() -> Object:
	return _port_reads.roster_ready(self)


## Whether [param player] keeps the methods gs-sim answers for; any other has its own called.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player, FcPlayer, PLAYER_HOOKS, "roster reads")


## Where the living players of [param players] stand, in its order, but for [param skip]; with [param teams], only those whose side
## is [param team] ([param mates]) or is not.
func places(players: Dictionary, skip: int, teams: GSTeamRoster, team: StringName, mates: bool) -> Array[Vector3]:
	var out: Array[Vector3] = []  # perf-lint: allow alloc gs-spawn keeps the list in the spawn's context, so it is a fresh one a spawn
	var native := ready()
	var ids: PackedInt32Array = native.living(players, skip)
	var at: PackedVector3Array = native.standing_at()
	for i in ids.size():
		if teams == null or (teams.team_of(str(ids[i])) == team) == mates:  # perf-lint: allow string_build gs-team's key, a player once a spawn
			out.append(at[i])
	return out




## Files [param roster] in [param world] by roster index and returns the slots `GSSimHullWorld.begin` takes: where each player
## stands, its hull's size (as tall as it is crouched), and 1 there | 2 alive | 4 its body gathers from the world. With
## [param bind] a body does. For stock lag compensation the world also holds each mover's view of the others.
## With a custom [param lags] rule, the movers it names use the game's gather.
# native-twin: GSSimRosterReads.hulls
func hulls(roster: Array[FcPlayer], ids: PackedInt64Array, world: Object, bind: bool, lagged: bool, lags: Callable) -> PackedFloat64Array:
	return ready().hulls(roster, ids, world, bind, lagged, lags)

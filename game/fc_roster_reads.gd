extends RefCounted
## The short loops over the players around a tick's other passes, in gs-sim (docs/native-server-tick.md):
## [code]GSSimRosterReads[/code].

const FcPlayer := preload("fc_player.gd")

## Calls answered here since the library was loaded.
static var passes: int = 0

const PLAYER_HOOKS: PackedStringArray = ["head_gate", "use_hull_world", "is_alive"]

var _native: Object = null
var _no_records := {}


## The native reads.
func ready() -> Object:
	if _native == null:
		_native = ClassDB.instantiate(&"GSSimRosterReads")
		_native.setup(is_plain)
	passes += 1
	return _native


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


## Tells each living player's Dictionary in [param into] (by id) where its body is and its size, and returns the living in [param ids]'
## order, those without a Dictionary too.
# native-twin: GSSimRosterReads.bodies
func bodies(ids: Array[int], players: Dictionary, into: Dictionary[int, Dictionary]) -> PackedInt32Array:
	return ready().bodies(ids, players, into)


## [method bodies] with their sides, as the map world's list: "team" is what [param sides] has for the side of the player's
## record in [param board] (null: everybody is side 0). Null when a player has no Dictionary yet.
# native-twin: GSSimRosterReads.bodies_sided
func bodies_sided(ids: Array[int], players: Dictionary, into: Dictionary[int, Dictionary], board: GSScoreboard, sides: Dictionary[int, int]) -> Variant:
	return ready().bodies_sided(ids, players, into, board._records if board != null else _no_records, sides)


## Files [param roster] in [param world] by roster index and returns the slots `GSSimHullWorld.begin` takes: where each player
## stands, its hull's size (as tall as it is crouched), and 1 there | 2 alive | 4 its body gathers from the world. With
## [param bind] a body does, unless [param lagged] and [param lags] (by id; invalid: everybody) says that player is lag-compensated.
# native-twin: GSSimRosterReads.hulls
func hulls(roster: Array[FcPlayer], ids: PackedInt64Array, world: Object, bind: bool, lagged: bool, lags: Callable) -> PackedFloat64Array:
	return ready().hulls(roster, ids, world, bind, lagged, lags)

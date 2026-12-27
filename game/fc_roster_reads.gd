extends RefCounted
## The short loops over the players around a tick's other passes, in gs-sim (cvar sv_native_roster_reads,
## docs/native-server-tick.md): [code]GSSimRosterReads[/code] where the callers otherwise walk the players in script.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayer := preload("fc_player.gd")
const FcSolidBody := preload("fc_solid_body.gd")

## cvar sv_native_roster_reads: 1 reads the players in gs-sim, 0 with the script loops (the fallback).
static var enabled := true
## Calls answered here since the library was loaded.
static var passes: int = 0

const PLAYER_HOOKS: PackedStringArray = ["head_gate", "use_hull_world", "is_alive"]
## Floats per slot of `GSSimHullWorld.begin`.
const HULL := 6

var _native: Object = null
var _no_records := {}
var _missing := false
var _has_living := -1
var _has_bodies := -1
## gs-sim's 133: the map bodies' sides with them, and crouched heights in [method hulls].
var _has_sides := -1


## The native reads, or null when they are off or gs-sim lacks them.
func ready() -> Object:
	if not enabled or _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_reads"):
			_missing = true
			FcNativePhases.warn_lacks("sv_native_roster_reads", "GSSimRosterReads")
			return null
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
	if native != null and _has_living < 0:
		_has_living = 1 if ClassDB.class_has_method(&"GSSimRosterReads", &"living") else 0
	if native != null and _has_living == 1:
		var ids: PackedInt32Array = native.living(players, skip)
		var at: PackedVector3Array = native.standing_at()
		for i in ids.size():
			if teams == null or (teams.team_of(str(ids[i])) == team) == mates:  # perf-lint: allow string_build gs-team's key, a player once a spawn
				out.append(at[i])
		return out
	for player: FcPlayer in players.values():
		if player == null or not player.is_alive() or player.controller == null or player.player_id == skip:
			continue
		if teams == null or (teams.team_of(str(player.player_id)) == team) == mates:  # perf-lint: allow string_build as above
			out.append(player.controller.state.position)
	return out


## Tells each living player's Dictionary in [param into] (by id) where its body is and its size, and returns the living in [param ids]'
## order, those without a Dictionary too; null when gs-sim cannot.
func bodies(ids: Array[int], players: Dictionary, into: Dictionary[int, Dictionary]) -> Variant:
	var native := ready()
	if native == null:
		return null
	if _has_bodies < 0:
		_has_bodies = 1 if ClassDB.class_has_method(&"GSSimRosterReads", &"bodies") else 0
	return native.bodies(ids, players, into) if _has_bodies == 1 else null


## [method bodies] with their sides, as the map world's list: "team" is what [param sides] has for the side of the player's
## record in [param board] (null: everybody is side 0). Null when gs-sim cannot, or a player has no Dictionary yet.
func bodies_sided(ids: Array[int], players: Dictionary, into: Dictionary[int, Dictionary], board: GSScoreboard, sides: Dictionary[int, int]) -> Variant:
	var native := ready()
	if native == null or not _sided():
		return null
	return native.bodies_sided(ids, players, into, board._records if board != null else _no_records, sides)


func _sided() -> bool:
	if _has_sides < 0:
		_has_sides = 1 if ClassDB.class_has_method(&"GSSimRosterReads", &"bodies_sided") else 0
	return _has_sides == 1


## Files [param roster] in [param world] by roster index and returns the slots `GSSimHullWorld.begin` takes: where each player
## stands, its hull's size, and 1 there | 2 alive | 4 its body gathers from the world. With [param bind] a body does, unless
## [param lagged] and [param lags] (by id; invalid: everybody) says that player is lag-compensated.
func hulls(roster: Array[FcPlayer], ids: PackedInt64Array, world: Object, bind: bool, lagged: bool, lags: Callable) -> PackedFloat64Array:
	var native := ready()
	if native != null:
		var filed: PackedFloat64Array = native.hulls(roster, ids, world, bind, lagged, lags)
		return filed if _sided() else _crouched(filed, roster)
	var data := PackedFloat64Array()
	data.resize(roster.size() * HULL)
	var lags_known := lags.is_valid()
	for i in range(roster.size()):
		var p := roster[i]
		var o := i * HULL
		var flags := 0
		# The controller and its state read once each (named gets on another object), not per field.
		var ctl: GSFpsController = p.controller if p != null else null
		var st: GSFpsState = ctl.state if ctl != null else null
		if st != null:
			var feet := st.position
			var tunables := ctl.tunables
			data[o] = feet.x
			data[o + 1] = feet.y
			data[o + 2] = feet.z
			data[o + 3] = tunables.radius
			data[o + 4] = tunables.stand_height
			flags = 1 | (2 if p.health.alive else 0)
			var gathers := bind and (not lagged or (lags_known and not bool(lags.call(ids[i]))))
			if p.use_hull_world(world, i, gathers) and gathers:
				flags |= 4
		elif p != null:
			var _off := p.use_hull_world(null, -1, false)
		data[o + 5] = flags
	return _crouched(data, roster)


## A crouched player's hull is as tall as they are crouched, for the script loop and for a gs-sim that files standing heights.
# hot-script: a property read a player, a write for the crouched ones only
func _crouched(data: PackedFloat64Array, roster: Array[FcPlayer]) -> PackedFloat64Array:
	for i in range(roster.size()):
		if data[i * HULL + 5] == 0.0:
			continue
		var ctl := roster[i].controller
		var crouch := ctl.state.crouch_fraction
		if crouch > 0.0:
			data[i * HULL + 4] = FcSolidBody.height_of(ctl)
	return data

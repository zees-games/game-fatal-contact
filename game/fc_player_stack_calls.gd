extends Node



const FcMapLayer := preload("fc_map_layer.gd")
const FcPlayer := preload("fc_player.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcSpawnDirector := preload("fc_spawn_director.gd")
const FcGlassTrace := preload("fc_glass_trace.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## The player-facing addons, stood up once and bound to the game. Seven addons that each know
## nothing about Fatal Contact, met here: session roster, sides, classes, spawns and physics settings.


## Typed as its native base on purpose: a typed reference back to fc_game.gd closes a
## preload cycle, and GDScript never frees the parser trees of scripts in a cycle (CI perf-smoke mem_mb).
var game: Node = null


var physics: GSPhysicsWorld = null
var roster: GSPlayerRoster = null
var teams: GSTeamRoster = null
var spawns: GSSpawnDirector = null
## [method _can_see_site]'s answers this tick, keyed by [code][from, to][/code], and the tick.
var _seen := {}
var _seen_tick := -1
## Whether no script replaces [constant SIGHT_HOOKS]: 1 or 0, -1 not asked yet.
var _sight_stock := -1
## gs-sim's spawn sight over a flat trace, whose own is only on an imported map's trace.
var _flat_sight: Object = null
var _occupancy: Object = null
const SIGHT_HOOKS: PackedStringArray = ["_traced_sight", "_can_see_site", "_site_seen_by_any"]


## The gs-team side for one of gs-match's team ids. [b]An id, not an index[/b]: gs-match's `standard_pair()` is Red `1` and Blue `2`, a spectator team `31`; treating `team_of()`'s answer as a position would put team 1 on gs-team's first side by luck and a spectator nowhere.
## So the id is looked up in the match's own ordered team list and the POSITION crosses over: the nth playing side there is the nth playing side here.
func _side_of_id(team_id: int) -> StringName:
	if game.match_node.teams == null or team_id <= 0:
		return &""

	var playing := teams.teams.playing_ids()
	var listed: Array[GSTeam] = game.teams()

	for i in range(listed.size()):
		if listed[i] != null and listed[i].id == team_id:
			return playing[i] if i < playing.size() else &""

	return &""


## The roster side whose match team claims a spawn point with one of [param tags], or
## empty for a point any side may use — which is every point outside a team mode.
func _side_of_tags(tags: Array[StringName]) -> StringName:
	if tags.is_empty():
		return &""

	for team in game.teams():
		if team != null and team.spawn_tag != &"" and tags.has(team.spawn_tag):
			return _side_of_id(team.id)

	return &""


func _alive_of_key(key: String) -> bool:
	var player: FcPlayer = game.player_for(int(key))
	return player != null and player.is_alive()


func _joined_tick_of_key(key: String) -> int:
	var record := roster.get_record(key)
	return record.joined_tick if record != null else 0


func _score_of_key(key: String) -> float:
	var score: GSPlayerScore = game.match_node.scoreboard.find(key)
	return float(score.score) if score != null else 0.0


## Where a player's EYES are, which is not where their feet are. gs-spectate's documentation is explicit: a chase camera derived from a capsule's origin sits in the floor and a first-person one is at the knees.
## The controller answers it, because it knows the eye height and the pitch.
func _pose_of_key(key: String) -> Transform3D:
	var player: FcPlayer = game.player_for(int(key))

	if player == null or player.controller == null:
		return Transform3D.IDENTITY

	return player.controller.eye_transform()


## Everybody alive who is an enemy of the spawning player: in a free-for-all everybody but them, in a team mode the other sides.
## The spawning player is never their own enemy: one respawned while alive (a map change, an admin) stood on the site being scored and scored it as the most dangerous place on the map.
func _enemy_positions(team: StringName, key: String = "") -> Array[Vector3]:
	# The MODE says whether there are sides, not gs-match's team manager: that exists in a free-for-all too, and the roster keeps whatever side a team mode left everybody on,
	# which told a free-for-all respawner its old team-mates were friends.
	var sided: bool = game.mode != null and game.mode.is_team_mode() and team != &""
	return game._reads.places(game._players, _id_of_key(key), teams if sided else null, team, false)


## The spawning player's side, alive, in a team mode; nobody in a free-for-all.
func _friend_positions(team: StringName, key: String = "") -> Array[Vector3]:
	if game.mode == null or not game.mode.is_team_mode() or team == &"" or teams == null:
		var nobody: Array[Vector3] = []  # perf-lint: allow alloc the spawn's context keeps it
		return nobody
	return game._reads.places(game._players, _id_of_key(key), teams, team, true)


## The player id a spawn key names, so a loop compares ints rather than building every player's key; -1 (nobody) for a key no
## player id prints as ("", a bot's text key, "007").
static func _id_of_key(key: String) -> int:
	if not key.is_valid_int():
		return -1
	var id := key.to_int()
	return id if str(id) == key else -1  # perf-lint: allow string_build once a spawn, not per player


## Whether an enemy at [param from] can see a site (eye height to head height) [b]through the map's own trace, the one shots use[/b]: a headless game's physics space holds no built-in map.
## Props are not in the trace (not cover a spawn should count on); the physics query is the fallback for a game with no combat yet.
## Answers are kept for the tick: a round start respawns everybody at once and the map and players do not move inside a tick.
func _can_see_site(from: Vector3, to: Vector3) -> bool:
	var tick: int = game.current_tick() if game != null else -1
	var native := _native_sight(tick)
	if native != null:
		var t_native := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		var clear: bool = native.sees(from, to)
		_tell_sight_rays()
		if t_native != 0: FcFrameProbe.lap(&"sp_see", t_native)
		return clear
	if tick != _seen_tick or tick < 0:
		_seen_tick = tick
		_seen.clear()
	var key := [from, to]
	var known: Variant = _seen.get(key)
	if known != null:
		return bool(known)
	var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var sees := _traced_sight(from, to)
	if t_lap != 0: FcFrameProbe.lap(&"sp_see", t_lap)
	_seen[key] = sees
	return sees


# native-twin: GSSimSpawnSight.tell_sight_rays
func _tell_sight_rays() -> void:
	var glass := game.combat.trace as FcGlassTrace
	if glass != null:
		glass.tell_sight_rays()


## gs-sim's spawn sight over an imported map's shot trace or a native flat one; null keeps the script's: another
## trace, or a script that replaces one of [constant SIGHT_HOOKS].
func _native_sight(tick: int) -> Object:
	if game == null or game.combat == null:
		return null
	var trace: GSTrace = game.combat.trace
	if trace == null:
		return null
	var is_flat: bool = trace.get_script() == GSTraceFlat and (trace as GSTraceFlat).is_native()
	if not is_flat and trace.get_script() != FcGlassTrace:
		return null
	if _sight_stock < 0:
		var root: Script = get_script()
		while root.get_base_script() != null:
			root = root.get_base_script()
		_sight_stock = 0 if GSNativeHooks.overridden(self, root, SIGHT_HOOKS, "spawn sight") else 1
	if _sight_stock == 0:
		return null
	if not is_flat:
		return (trace as FcGlassTrace).spawn_sight(tick, FcPlayer.eye_height())
	var flat := trace as GSTraceFlat
	flat.prepare()
	if _flat_sight == null:
		_flat_sight = FcSideLoops.make_native(&"GSSimSpawnSight", &"begin_flat")
	if _flat_sight == null or flat._bvh == null:
		return null
	_flat_sight.begin_flat(tick, flat._bvh, flat.floor_y, FcPlayer.eye_height())
	return _flat_sight


## A scatter pick's draws ([member FcSpawnDirector.draw_clear_fn]) with [method _site_seen_by_any] asked of each site, in one
## native call over an imported map's trace. Empty where the script draws.
# native-twin: GSSimSpawnSight.draw_clear
func _draw_clear(weights: PackedFloat64Array, total: float, sites: PackedVector3Array, enemies: PackedVector3Array, budget: int, rng: RandomNumberGenerator) -> PackedFloat64Array:
	if game == null or game.combat == null:
		return PackedFloat64Array()
	var native := _native_sight(game.current_tick())
	if native == null or not native.has_method(&"draw_clear"):  # perf-lint: allow dynamic_call once a spawn
		return PackedFloat64Array()
	var t_native := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var found: PackedFloat64Array = native.draw_clear(weights, total, sites, enemies, budget, rng)
	_tell_sight_rays()
	if t_native != 0: FcFrameProbe.lap(&"sp_see", t_native)
	return found


## Whether any of [param enemies] can see a site at [param at]: [method _can_see_site]'s answer for each, the same
## memo, stopping at the first enemy that sees, in one native call where the trace has one.
func _site_seen_by_any(at: Vector3, enemies: Array) -> bool:
	var native := _native_sight(game.current_tick() if game != null else -1)
	if native != null:
		var t_native := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		var met: bool = native.seen_by_any(at, enemies)
		_tell_sight_rays()
		if t_native != 0: FcFrameProbe.lap(&"sp_see", t_native)
		return met
	for e: Variant in enemies:
		if _can_see_site(e as Vector3, at):
			return true
	return false


## [method _can_see_site]'s one pair for a trace gs-sim does not walk, a script that replaces it, and a game with no combat yet.
func _traced_sight(from: Vector3, to: Vector3) -> bool:
	var eye := from + Vector3(0, FcPlayer.eye_height(), 0)
	var head := to + Vector3(0, FcPlayer.eye_height(), 0)
	var trace: GSTrace = game.combat.trace if game != null and game.combat != null else null

	if trace != null:
		var span := head - eye
		var length := span.length()
		if length <= 0.05:
			return true
		# A flat trace's line_of_sight is the same world ray, native and with no hit built; shortened by the 5 cm a hit at the very end was always forgiven.
		# Not the physics trace's: FcGlassTrace's sight query lets the jail glass through, which ray() does not, and spawns have always used ray().
		if trace is GSTraceFlat:
			return trace.line_of_sight(eye, eye + span * ((length - 0.05) / length))
		var hit := trace.ray(eye, span / length, length)
		return not hit.ok() or hit.distance >= length - 0.05

	if physics == null or not is_inside_tree():
		return false

	return physics.query().line_of_sight_3d(get_viewport().find_world_3d(), eye, head)


## Puts [param node] on the layout's [param layer_id] layer, with that layer's mask.
func classify(node: Node, layer_id: StringName) -> GSResult:
	if physics == null or physics.layout == null:
		return GSResult.fail(GSError.CODE_STATE, "No collision layout.")

	return physics.classify(node, layer_id)


## Puts every collision object under [param root] on [param layer_id]: one call for a level, so
## `FcMap` keeps physics decisions out of its box list. Non-collision nodes are skipped.
## Returns how many were classified.
func classify_tree(root: Node, layer_id: StringName) -> int:
	if root == null or physics == null or physics.layout == null:
		return 0

	var done := 0

	# Importer hull bodies (clip, fence, glass) and the sky mark keep their layers, or shots and sight could not tell them from a wall.
	if GSMapGlassSight.is_exempt(root) or root.is_in_group(FcBspMap.SKY_GROUP):
		return 0

	if root is CollisionObject3D or root is CollisionObject2D:
		if classify(root, layer_id).ok:
			done += 1

	for child in root.get_children():
		done += classify_tree(child, layer_id)

	return done


## Spawn sites closer than this to a living player count as occupied, in metres.
const SPAWN_OCCUPIED_RADIUS := 1.5


## Tells gs-spawn who stands on which site; only needed for the strict `one_per_spawn` rule, which refuses an occupied site. The spawning player does not occupy a site against themselves.
func _push_spawn_occupancy(director: GSSpawnDirector, except_key: String) -> void:
	var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	if _occupancy == null:
		_occupancy = FcSideLoops.make_native(&"GSSimSpawnPick", &"occupy")
	if _occupancy != null:
		_occupancy.occupy(director.sites(), game._players, _id_of_key(except_key), SPAWN_OCCUPIED_RADIUS)
	if t_lap != 0: FcFrameProbe.lap(&"sp_occupancy", t_lap)


## The map layer's spawns, then [param profiles]' (F9) over them.
func _load_overrides(profiles: GSProfileSet) -> GSResult:
	FcMapLayer.apply_spawns(spawns.sites(), String(game.map.id))
	return spawns.load_overrides(profiles, String(game.map.id))

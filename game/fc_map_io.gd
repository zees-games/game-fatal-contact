extends Node
## A converted map's doors, lifts and buttons in the arena: gs-map's mover world built on every machine, the host's use key, and the client's mirror.
## A map with no movers gets none of this (`build` returns null), so it pays nothing per frame.

const CHANNEL := "arena.map_io"
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPaths := preload("fc_paths.gd")
const FcContent := preload("fc_content.gd")
const FcPlayer := preload("fc_player.gd")

## The host's clock source and the client's mirror of it.
var world: GSMapWorld = null
var use: GSMapUse = null
var transport: GSMapStateTransport = GSMapStateTransport.new()
var is_authority := true
var game = null
## One body dictionary per player, refilled each tick, and the tick's living ones.
var _body_of: Dictionary[int, Dictionary] = {}
var _living: Array[Dictionary] = []
## The map's team number of each side this tick, so it is worked out once per side.
var _source_teams: Dictionary[int, int] = {}
## A Day of Defeat map, whose filters count Allies (this game's blue) as 2 and Axis (red) as 3: the other way round from TF and CS.
var _dod := false


## The world for the game's current map, or null when the map is built in, has no converted world, or has no movers.
## [param use_rules] is the game's one GSMapUse (its cvars outlive the map).
static func build(game, use_rules: GSMapUse):
	var plan := _plan(game)
	if plan.is_empty():
		return null
	return _finish(plan, game, use_rules, GSMapWorld.build(plan.mesh, plan.hooks, plan.options))


## [method build] in slices behind the loading cover: awaits [param slice] so no frame carries the whole world.
static func build_async(game, use_rules: GSMapUse, slice: GSFrameSlice):
	var plan := _plan(game)
	if plan.is_empty():
		return null
	var made: GSResult = await GSMapWorld.build_async(plan.mesh, plan.hooks, plan.options, slice)
	return _finish(plan, game, use_rules, made)


## The linked world of [param map] that has movers in its `.json` but no `.bin` beside it (git ignores the bins, so a
## copy of tracked files alone lacks them), or "" when none does.
static func half_world(map: FcMap) -> String:
	for root: String in [FcBspMap.WORLD_ROOT, FcBspMap.WORLD_ROOT_DM]:
		var prefix := FcPaths.rebase(root).path_join(String(map.id)).path_join(String(map.id))
		if FileAccess.file_exists(prefix + ".bin") or not FileAccess.file_exists(prefix + ".json"):
			continue
		var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".json"))
		if manifest is Dictionary and not ((manifest as Dictionary).get("movers", []) as Array).is_empty():
			return prefix
	return ""


static func _plan(game) -> Dictionary:
	var map = game.map
	if map == null or not map.is_imported() or not (FcMap.use_worlds or map.local_prefix != ""):
		return {}
	var prefix := FcBspMap.world_prefix(String(map.id), map.manifest_path.get_base_dir())
	if prefix.is_empty():
		var half := half_world(map)
		if not half.is_empty():
			GSLog.warn(CHANNEL, "a map's world has no .bin here; its doors stay solid walls", {"map": String(map.id), "world": half})
		return {}
	var got: GSResult = GSMapBspMesh.load_prefix(prefix)
	if not got.ok:
		GSLog.warn(CHANNEL, "a map's world would not read; its doors stay solid walls", {"map": String(map.id), "why": got.error.message})
		return {}
	var mesh: GSMapBspMesh = got.value
	if (mesh.manifest.get("movers", []) as Array).is_empty():
		return {}
	var node = load(FcPaths.rebase("res://game/fc_map_io.gd")).new()
	node.name = "MapIo"
	node.is_authority = game.is_authority
	var hooks := {}
	if game.is_authority:
		hooks["send_fn"] = node.transport.send
	var surfaces := FcPaths.rebase("res://assets/surfaces")
	return {"node": node, "mesh": mesh, "hooks": hooks, "options": {
		"movers_only": true, "environment": false, "props": false, "sounds": false,
		"draw": not GSPlatform.is_headless(), "authoritative": game.is_authority,
		"rate": game.tick_rate, "map_id": String(map.id),
		"surfaces_root": surfaces if DirAccess.dir_exists_absolute(surfaces) else GSMapSurfaces.DEFAULT_ROOT,
	}}


static func _finish(plan: Dictionary, game, use_rules: GSMapUse, made: GSResult):
	var node = plan.node
	if not made.ok:
		GSLog.warn(CHANNEL, "a map's movers would not build", {"map": String(game.map.id), "why": made.error.message})
		node.free()
		return null
	node.game = game
	node.world = made.value
	node.read_numbering(node.world.io)
	node.world.io.carry_fn = node._carry
	node.world.io.damage_fn = node._damage
	node.add_child(node.world)
	node.own_filtered_hurts(game.map.mechanics)
	node.transport.flush_on(node.world.io)
	use_rules.attach(node.world)
	node.use = use_rules
	if game.is_authority:
		node.end_setup()
	var root: Variant = game.map.collision_root
	if root is Node and is_instance_valid(root):
		var _released := FcBspMap.release_mover_hulls(root, node.world)
	GSLog.debug(CHANNEL, "movers built", {"map": String(game.map.id), "authority": game.is_authority})
	return node


## A TF map holds its spawns shut (gate doors, a toggled clip over the exit) until its round timer's setup ends.
## The arena has no setup phase and no such timer, so the timer's outputs are fired once, as the world is built.
func end_setup() -> void:
	for e: GSMapEntity in world.io.entities:
		if e.classname == "team_round_timer":
			var _fired: GSResult = world.io.raise(e.index, "OnSetupFinished")


## The host runs the logic one tick with the living players as the bodies movers carry, push and crush.
func tick() -> void:
	if is_authority and world != null:
		world.step(bodies())


## GS-map body dictionaries for the living players; `body` is the player id. The dictionaries and the array are the
## same ones every tick: copy what must outlive it.
# native-twin: GSSimRosterReads.bodies_sided
func bodies() -> Array:
	_living.clear()
	_source_teams.clear()
	if game == null:
		return _living
	if _sides_known():
		var sided: Variant = game._reads.bodies_sided(game.player_ids(), game._players, _body_of, _board(), _source_teams)
		if sided != null:
			return sided
	var living: Variant = game._reads.bodies(game.player_ids(), game._players, _body_of)
	if living != null:
		for id: int in living as PackedInt32Array:
			if not _body_of.has(id):
				_measure(id, game.player_for(id))
			_take_side(id)
		return _living
	for id: int in game.player_ids():
		var p = game.player_for(id)
		if p == null or not p.is_alive() or p.controller == null:
			continue
		_measure(id, p)
		_take_side(id)
	return _living


## Fills [member _source_teams] for every side in play. False off the authority, whose sides are the replicated ones.
# hot-script: one pass over the sides in play (two to four) once a tick, not over the players
func _sides_known() -> bool:
	if not game.is_authority:
		return false
	for side: GSTeam in game.teams():
		_source_teams[side.id] = source_team_of(side.id)
	return true


# hot-script: one lookup a tick, no loop
func _board() -> GSScoreboard:
	var node: GSMatch = game.match_node
	return node.teams.scoreboard if node != null and node.teams != null else null


func _measure(id: int, p: FcPlayer) -> void:
	if not _body_of.has(id):
		_body_of[id] = {"id": id, "body": id}
	var body: Dictionary = _body_of[id]
	var tunables: GSFpsTunables = p.controller.tunables
	body["position"] = p.controller.state.position
	body["height"] = tunables.stand_height
	body["radius"] = tunables.radius


func _take_side(id: int) -> void:
	var body: Dictionary = _body_of[id]
	var team: int = game.team_of(id)
	if not _source_teams.has(team):
		_source_teams[team] = source_team_of(team)
	var source_team := _source_teams[team]
	if source_team != 0:
		body["team"] = source_team
	else:
		body.erase("team")
	_living.append(body)


## Reads once per map, from the entities in [param io], which way round the map numbers its two sides.
# hot-script: once per map build
func read_numbering(io: GSMapIO) -> void:
	_dod = io.entities.any(func(e: GSMapEntity) -> bool: return e.classname.begins_with("dod_"))


## The live map runs its team-filtered hurts itself, so the manifest's copies of them, which hurt everybody, go.
# hot-script: once per map build
func own_filtered_hurts(mechanics: FcMap.FcMapMechanics) -> void:
	if mechanics == null or world.volumes == null:
		return
	var fields: Array[AABB] = []
	for node: GSMapVolumeNode in world.volumes.nodes:
		if node.volume != null and node.volume.kind == "hurt" and node.volume.filter not in ["", "<null>"]:
			fields.append(node.volume.bounds())
	var dropped := mechanics.drop_hurts_inside(fields)
	if dropped > 0:
		GSLog.info(CHANNEL, "team-filtered hurts left to the live map", {"map": String(game.map.id), "dropped": dropped})


## The team number the map's filters speak (Source's 2 red, 3 blue; swapped on a Day of Defeat map) for one of this game's sides,
## by the spawn tag that sends the side to its own end of the map; 0 for a free-for-all and for a side with no such end, so a filter on a team asks nothing of them.
func source_team_of(team_id: int) -> int:
	if team_id == 0 or game == null:
		return 0
	var side: GSTeam = game.team_def(team_id)
	if side == null:
		return 0
	match side.spawn_tag:
		&"red":
			return 3 if _dod else 2
		&"blue":
			return 2 if _dod else 3
	return 0


func _carry(body, velocity: Vector3, _mover) -> void:
	var p = game.player_for(int(body)) if game != null else null
	if p != null and p.controller != null:
		p.controller.state.position += velocity / float(game.tick_rate)


func _damage(body, amount: float, _kind: String, _attacker) -> void:
	var p = game.player_for(int(body)) if game != null else null
	if p == null or game.combat == null or not p.is_alive():
		return
	var damage := GSDamage.make(0, int(body), amount, game.combat.damage_type(FcContent.DAMAGE_WORLD))
	damage.tick = game._tick
	game.combat.apply_damage(damage)


## A client's mirror ticks with the physics clock between the host's messages.
func _ready() -> void:
	# Only a client mirrors the clock; the authority's world is stepped by the sim.
	set_physics_process(not is_authority)


# hot-script: one call into the map IO clock, which only works when an output is due
func _physics_process(_delta: float) -> void:
	if not is_authority and world != null:
		var since := GSFrameCost.now()
		world.io.advance(1)
		GSFrameCost.add(&"arena.map_io", since)


func add_peer(peer: int) -> void:
	if is_authority and world != null:
		world.add_peer(peer)


func remove_peer(peer: int) -> void:
	if world != null:
		world.remove_peer(peer)


## Client side: one state payload from the host (a snapshot, a change list or a batch of them).
func receive(payload: Dictionary) -> void:
	if is_authority or world == null:
		return
	var list: Array = payload.get("messages", [payload]) if str(payload.get("type", "")) == GSMapStateTransport.TYPE_BATCH else [payload]
	for m in list:
		if m is Dictionary:
			var tick := int(m.get("tick", 0))
			if tick > world.io.now:
				world.io.now = tick
			var _r := world.apply_state(m)


## Presses the usable thing a player looks at in reach; true when there was one (so the key is spent), even if it was cooling down. Host only.
func press_for(player, id: int) -> bool:
	if not is_authority or use == null:
		return false
	var info := aim_of(player)
	if info.is_empty() or not bool(info["in_range"]):
		return false
	var _pressed := use.press_entity(int(info["index"]), id, id, info["at"])
	return true


## The prompt info for an eye at [param from] looking along [param dir], or empty.
func aim_from(from: Vector3, dir: Vector3) -> Dictionary:
	if use == null or world == null or not is_inside_tree():
		return {}
	return use.aim(world.get_world_3d().direct_space_state, from, dir)


func aim_of(player) -> Dictionary:
	return aim_from(player.muzzle_position(), player.aim_direction())


func describe() -> Dictionary:
	return {"authority": is_authority, "tick": world.io.now if world != null else -1, "payloads": transport.payloads}

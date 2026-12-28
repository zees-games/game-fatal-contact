extends Node
## A converted map's doors, lifts and buttons in the arena: gs-map's mover world built on every machine, the host's use key, and the client's mirror.
## A map with nothing that moves, breaks or blows up gets none of this (`build` returns null), so it pays nothing per frame.

const CHANNEL := "arena.map_io"
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPaths := preload("fc_paths.gd")
const FcContent := preload("fc_content.gd")
const FcPlayer := preload("fc_player.gd")
const FcMapRound := preload("fc_map_round.gd")
const Barriers := preload("fc_team_barriers.gd")
const Teleports := preload("fc_map_teleports.gd")
## Metres a teleport sets a body above its landing mark, as the baked pits do, so no sole starts inside the floor.
const LANDING_LIFT := 0.4572

## The host's clock source and the client's mirror of it.
var world: GSMapWorld = null
var use: GSMapUse = null
## The map's rounds: its setup phase, its fresh start each round, its capture outputs.
var rounds: FcMapRound = null
var transport: GSMapStateTransport = GSMapStateTransport.new()
var is_authority := true
var game = null
var _nobody: Array[Dictionary] = []
var _no_records := {}
## A Day of Defeat map, whose filters count Allies (this game's blue) as 2 and Axis (red) as 3: the other way round from TF and CS.
var _dod := false


## The world for the game's current map, or null when the map is built in, has no converted world, or has no logic to run.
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


## The linked world of [param map] that has logic to run in its `.json` but no `.bin` beside it (git ignores the bins, so a
## copy of tracked files alone lacks them), or "" when none does.
static func half_world(map: FcMap) -> String:
	for root: String in [FcBspMap.WORLD_ROOT, FcBspMap.WORLD_ROOT_DM]:
		var prefix := FcPaths.rebase(root).path_join(String(map.id)).path_join(String(map.id))
		if FileAccess.file_exists(prefix + ".bin") or not FileAccess.file_exists(prefix + ".json"):
			continue
		var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".json"))
		if manifest is Dictionary and _has_logic(manifest):
			return prefix
	return ""


## Whether a map has anything for this node to run: things that move, brushes that break, targets for a bomb.
static func _has_logic(manifest: Dictionary) -> bool:
	if not (manifest.get("movers", []) as Array).is_empty() or not (manifest.get("breakables", []) as Array).is_empty():
		return true
	return (manifest.get("entities", []) as Array).any(func(rec: Dictionary) -> bool: return str(rec.get("classname", "")) == "dod_bomb_target")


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
	if not _has_logic(mesh.manifest) and not (Teleports.live(map) and Teleports.any_picky(mesh.manifest)):
		return {}
	var node = load(FcPaths.rebase("res://game/fc_map_io.gd")).new()
	node.name = "MapIo"
	node.is_authority = game.is_authority
	var hooks := {}
	if game.is_authority:
		hooks["send_fn"] = node.transport.send
	var surfaces := FcPaths.rebase("res://assets/surfaces")
	var turned := (mesh.manifest.get("entities", []) as Array).any(func(rec: Dictionary) -> bool: return str(rec.get("classname", "")).begins_with("dod_"))
	return {"node": node, "mesh": mesh, "hooks": hooks, "options": {
		"movers_only": true, "environment": false, "props": false, "sounds": false,
		# The panels that ride a door; the drawn world leaves them out (maps/fc_bsp_map.gd _draw_plan).
		"followers": true,
		# maps/fc_bsp_map.gd builds the panes on both ends; `bind_panes` below hands them to the map's logic.
		"glass": false,
		"layers": Barriers.layers(turned),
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
	# A client may have adopted another rate while the movers were built in slices.
	node.world.io.rate = game.tick_rate
	node.world.touch_doors = true
	node.world.touch_interval_steps = maxi(1, game.tick_rate / 4)
	node.read_numbering(node.world.io)
	node.world.io.carry_fn = node._carry
	node.world.io.damage_fn = node._damage
	if Teleports.live(game.map) and node.world.volumes != null:
		node.world.io.move_fn = node._move
		var _dropped := Teleports.drop_picky(game.map, node.world.volumes.nodes)
	node.add_child(node.world)
	node.own_filtered_hurts(game.map.mechanics)
	node.transport.flush_on(node.world.io)
	use_rules.attach(node.world)
	node.use = use_rules
	use_rules.hold_fn = node.near_use
	node.rounds = FcMapRound.new(game, node)
	var root: Variant = game.map.collision_root
	if root is Node and is_instance_valid(root):
		var _released := FcBspMap.release_mover_hulls(root, node.world)
		var panes: Array[GSMapGlass] = []
		for child: Node in (root as Node).get_children():
			if child is GSMapGlass:
				panes.append(child)
		var _bound: int = node.world.bind_panes(panes)
	GSLog.debug(CHANNEL, "movers built", {"map": String(game.map.id), "authority": game.is_authority})
	return node


## The host runs the logic one tick with the living players as the bodies movers carry, push and crush.
# hot-script: rules two calls a tick into the map's logic and its bomb targets, no loop
func tick() -> void:
	if is_authority and world != null:
		var living := bodies()
		world.step(living)
		rounds.bombs.step(self, living)


## GS-map body dictionaries for the living players; `body` is the player id. The dictionaries are the
## same ones every tick: copy what must outlive it.
# native-twin: GSSimRosterReads.map_bodies
func bodies() -> Array:
	var reads: Object = game._reads.ready() if game != null else null
	if reads == null:
		return _nobody
	var node: GSMatch = game.match_node
	var board: GSScoreboard = node.teams.scoreboard if node != null and node.teams != null else null
	return reads.map_bodies(game.player_ids(), game._players, board._records if board != null else _no_records, game.teams(), _dod)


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
# hot-script: rules asked when a point, flag or round changes, never in a tick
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


## The side of this game the map numbers [param source_team], 0 for none: [method source_team_of] the other way round.
# hot-script: rules when a bomb goes off
func side_of(source_team: int) -> int:
	if source_team == 0 or game == null:
		return 0
	return 1 if source_team_of(1) == source_team else (2 if source_team_of(2) == source_team else 0)


func _carry(body, velocity: Vector3, _mover) -> void:
	var p = game.player_for(int(body)) if game != null else null
	if p != null and p.controller != null:
		p.controller.state.position += velocity / float(game.tick_rate)


## The map sends a body to a teleport's landing. Its pushes and gravity are the arena's own (gs-sim, predicted), so they pass by here.
# hot-script: rules when a player enters a teleport
func _move(body, motion) -> void:
	var p = game.player_for(int(body)) if game != null and motion is Transform3D else null
	if p != null and p.controller != null and p.is_alive():
		p._volumes_send(motion.origin + Vector3.UP * LANDING_LIFT, rad_to_deg(motion.basis.get_euler().y))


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
			# The host's tick is the clock, back as well as on: this mirror runs ahead of a host that ticks late, and the
			# world refuses a message older than its clock.
			world.io.now = int(m.get("tick", 0))
			var _r := world.apply_state(m)


## Presses the usable thing a player looks at in reach; true when there was one (so the key is spent), even if it was cooling down. Host only.
func press_for(player, id: int) -> bool:
	if not is_authority or use == null:
		return false
	var info := aim_of(player)
	if info.is_empty() or not bool(info["in_range"]):
		return false
	var _pressed := use.press_entity(int(info["index"]), id, id, info["at"], source_team_of(game.team_of(id)))
	return true


## The use key of player [param id] came up: a charge half set or half taken off stays as it was. Host only.
# hot-script: rules when a use key comes up
func release_for(id: int) -> void:
	if is_authority and use != null:
		use.release(id)


## A map that goes away lets go of every key held on it: a bomb target and its unfinished hold keep each other alive.
func _exit_tree() -> void:
	for id: int in game.player_ids():
		release_for(id)


## Whether player [param id] lives and is still near enough to [param entity] to finish what its use key began.
# hot-script: rules asked when a held key's time is over
func near_use(id: Variant, entity: GSMapEntity) -> bool:
	var player = game.player_for(int(id))
	return player != null and player.is_alive() and player.muzzle_position().distance_to(entity.origin(world.io)) <= use.reach + 0.5


## The prompt info for an eye at [param from] looking along [param dir], or empty. [param id] is the looker, whose side a bomb target asks for.
func aim_from(from: Vector3, dir: Vector3, id: int = 0) -> Dictionary:
	if use == null or world == null or not is_inside_tree():
		return {}
	return use.aim(world.get_world_3d().direct_space_state, from, dir, [], source_team_of(game.team_of(id)) if id != 0 and game != null else 0)


func aim_of(player) -> Dictionary:
	return aim_from(player.muzzle_position(), player.aim_direction(), int(player.player_id) if "player_id" in player else 0)


func describe() -> Dictionary:
	return {"authority": is_authority, "tick": world.io.now if world != null else -1, "payloads": transport.payloads}

extends Node
## A converted map's physics props: gs-props' GSPropPhysField built on every end from the map document's `phys_props`, the
## server's explosions of them, and what a tick hands the field. A map with none gets no node ([method build] is null).
## The shape comes from the map's own data on every end (never the drawn model), so server and client agree on it.

## Every prop is back where the map has it, for the network side.
signal was_reset

const CHANNEL := "arena.map_props"
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcPropHulls := preload("../maps/fc_prop_hulls.gd")
const FcPaths := preload("fc_paths.gd")
const FcContent := preload("fc_content.gd")
const FcPlayer := preload("fc_player.gd")
const FcTraceMirror := preload("fc_trace_mirror.gd")
const FcMapLayer := preload("fc_map_layer.gd")
const PropRows := preload("res://addons/gs_props/runtime/gs_prop_phys_rows.gd")

## A person in the way of a prop, in metres.
const RADIUS := 0.35
const HEIGHT := 1.8
## The radius that keeps a dead player from pushing anything.
const NOBODY := -1000.0
## The id an exploding prop's blast is known by.
const WEAPON := &"barrel"
## Props added before a sliced build asks whether the frame is spent.
const PER_STEP := 8

var field: GSPropPhysField = null
var game: Node = null
## Called after each of the authority's steps: the network side ([FcNetProps]).
var after_step := Callable()
var _gather: Object = null
var _players := []
var _radii := PackedFloat64Array()
var _heights := PackedFloat64Array([HEIGHT])
var _projectiles: Object = null
var _carried := false
## The physics frame the last body was made in ([method tick]).
var _made_at := 0


## The props of [param p_game]'s current map, in the tree and built, or null when it has none.
static func build(p_game: Node):
	var made = _make(p_game)
	if made == null:
		return null
	var rows: Array = p_game.map.collision_root.get_meta(FcPropHulls.ROWS)
	var mesh: GSMapBspMesh = made._world_mesh()
	var drawn := []
	if made.field.draw and mesh != null:
		drawn = mesh.prop_stand_ins(rows)
	for i in rows.size():
		made._add(rows, drawn, mesh, i)
	made._finish(rows, drawn)
	return made


## [method build] in slices behind the loading cover. Null as well when the map changed meanwhile.
static func build_async(p_game: Node, slice: GSFrameSlice):
	var made = _make(p_game)
	if made == null:
		return null
	var root: Node3D = p_game.map.collision_root
	var rows: Array = root.get_meta(FcPropHulls.ROWS)
	var mesh: GSMapBspMesh = made._world_mesh()
	var drawn := []
	if made.field.draw and mesh != null:
		drawn = await mesh.prop_stand_ins_async(slice, rows)
	for i in rows.size():
		if not is_instance_valid(made) or not is_instance_valid(root) or not is_instance_valid(p_game) or p_game.map.collision_root != root:
			for j in range(i, drawn.size()):
				var left: Variant = (drawn[j] as Dictionary).get("node")
				if left is Node:
					(left as Node).free()
			if is_instance_valid(made):
				made.free()
			return null
		made._add(rows, drawn, mesh, i)
		if i % PER_STEP == PER_STEP - 1 and slice.due():
			await slice.pause()
	if not is_instance_valid(made):
		return null
	made._finish(rows, drawn)
	return made


## Takes [param made] away with its field. Null, for the caller to keep.
static func drop(made: Node) -> Node:
	if made != null and is_instance_valid(made):
		made.free()
	return null


static func _make(p_game: Node):
	var map: Variant = p_game.map
	if map == null or map.collision_root == null:
		return null
	var _edited := FcPropHulls.merge_rows(map.collision_root, String(map.id), p_game.is_authority)
	if not (map.collision_root as Node).has_meta(FcPropHulls.ROWS):
		return null
	var made = load(FcPaths.rebase("res://game/fc_map_props.gd")).new()
	made.name = "MapProps"
	made.game = p_game
	p_game.add_child(made)
	var f := GSPropPhysField.new()
	f.name = "Field"
	f.authoritative = p_game.is_authority
	f.draw = not GSPlatform.is_headless()
	var stack: Variant = p_game.player_stack
	var layout: GSPhysicsLayout = stack.physics.layout if stack != null and stack.physics != null else GSPhysicsLayout.shooter_3d()
	f.prop_layer = layout.layer_mask(&"prop")
	f.prop_mask = layout.collision_mask(&"prop")
	f.walls = layout.mask_of([&"world"] as Array[StringName])
	f.rules = {"kill_y": map.floor_y - 40.0}
	f.draw_blast = made._draw_blast
	made.add_child(f)
	made.field = f
	var _on := f.exploded.connect(made._on_exploded)
	return made


func _world_mesh() -> GSMapBspMesh:
	var map: Variant = game.map
	var prefix := FcBspMap.world_prefix(String(map.id), String(map.manifest_path).get_base_dir())
	if prefix.is_empty():
		return null
	var got: GSResult = GSMapBspMesh.load_prefix(prefix)
	return got.value if got.ok else null


## Row [param i]: the hulls it had in the map's solid, else the box the converter measured, else its size.
func _add(rows: Array, drawn: Array, mesh: GSMapBspMesh, i: int) -> void:
	var row: Dictionary = rows[i]
	var hulls: Array = (game.map.collision_root.get_meta(FcPropHulls.HULLS) as Array)[i]
	var stand_in := {"hulls": hulls} if not hulls.is_empty() else {"boxes": [_box(row, mesh)]}
	if i < drawn.size():
		var node: Variant = (drawn[i] as Dictionary).get("node")
		if not row.has("layer"):
			stand_in["node"] = node
		elif node is Node:
			(node as Node).free()  # the editor's layer draws what it placed, on this body ([method carry_placed])
	var _id := field.add_prop(row, stand_in)


static func _box(row: Dictionary, mesh: GSMapBspMesh) -> Dictionary:
	if row.get("size") is Array:  # the editor's rows say their box
		return {"size": _v3(row["size"]), "transform": Transform3D(PropRows.basis_of(row), _v3(row.get("middle", row["at"])))}
	var props: Array = mesh.manifest.get("props", []) if mesh != null else []
	var index := int(row.get("prop", -1))
	var record: Dictionary = props[index] if index >= 0 and index < props.size() else {}
	if record.get("bounds") is Dictionary:
		var b: Dictionary = record["bounds"]
		return {"size": _v3(b["box"]), "transform": Transform3D(Basis(Vector3.UP, deg_to_rad(float(b.get("yaw", 0.0)))), _v3(b["at"]))}
	# Said here, or the field would measure the drawn model, which a server does not have.
	var side := maxf(float(row.get("size", 0.5)) * float(row.get("scale", 1.0)), 0.05)
	return {"size": Vector3.ONE * side, "transform": Transform3D(Basis(Vector3.UP, deg_to_rad(float(row.get("yaw", 0.0)))),
		_v3(row["at"]) + Vector3.UP * side * 0.5)}


static func _v3(from: Array) -> Vector3:
	return Vector3(from[0], from[1], from[2])


func _finish(rows: Array, drawn: Array) -> void:
	_made_at = Engine.get_physics_frames()
	var unseen := 0
	for i in rows.size():
		if field.draw and not (rows[i] as Dictionary).has("layer") and (i >= drawn.size() or field.body_of(i).find_children("*", "VisualInstance3D", true, false).is_empty()):
			unseen += 1
	if unseen > 0:
		GSLog.warn(CHANNEL, "physics props nobody can see: their models are not here", {"map": String(game.map.id), "props": unseen})
	if field.authoritative:
		var _on: int = game.match_state_changed.connect(_on_match_state)
	carry_placed()
	FcTraceMirror.hold(game.map.collision_root, field)
	if field.authoritative and GSSim.has(&"contacts"):
		_gather = ClassDB.instantiate(&"GSSimBotContacts")
		if _gather != null and not _gather.has_method(&"gather"):
			_gather = null
		elif _gather != null and _gather.has_method(&"gather_stock"):
			_gather.call(&"gather_stock", FcPlayer, GSFpsState, GSWeaponArsenal)
		var _joins: int = game.player_added.connect(_on_people_changed.unbind(1))
		_on_people_changed()
	GSLog.info(CHANNEL, "physics props", {"map": String(game.map.id), "props": rows.size(), "authority": field.authoritative})


## The props somebody placed in the map editor are drawn by its layer: it is given their bodies to follow, once, when it is here.
func carry_placed() -> void:
	if not _carried:
		_carried = FcMapLayer.carry_phys(field, FcPropHulls.rows_on(game.map.collision_root), String(game.map.id), field.authoritative)


# native-twin: GSSimBotContacts.gather
## One tick of the authority's props, after the shots.
func tick(delta: float) -> void:
	if not field.authoritative:
		return
	if _projectiles != game.projectiles:
		_projectiles = game.projectiles
		if _projectiles != null and not _projectiles.is_connected(&"detonated", _on_detonated):
			_projectiles.connect(&"detonated", _on_detonated)  # perf-lint: allow alloc once per map
	var air: Variant = game.get(&"air")
	# Not before the physics server has stepped the new bodies once: a push before that step goes off hundreds of times too
	# hard, so a map that loaded in a storm threw its props.
	if air != null and Engine.get_physics_frames() > _made_at + 1:
		field.wind = air.wind
	var feet := PackedVector3Array()
	var going := PackedVector3Array()
	if _gather != null and not _players.is_empty() \
			and int(_gather.call(&"gather", _players, [], false, 0.0, 0.0, false, false, false)) == _players.size():  # perf-lint: allow dynamic_call one call per tick; the class is optional, so named
		feet = _gather.call(&"positions")  # perf-lint: allow dynamic_call one call per tick
		going = _gather.call(&"velocities")  # perf-lint: allow dynamic_call one call per tick
	field.step(delta, feet, going, _radii, _heights)
	if after_step.is_valid():
		after_step.call()  # perf-lint: allow dynamic_call one call a tick, the network side


## Somebody joined or left: who the gather reads, and who is told of a death.
func _on_people_changed() -> void:
	_players = []
	for id: int in game.player_ids():
		var player: FcPlayer = game.player_for(id)
		if player == null:
			continue
		_players.append(player)
		if not player.tree_exiting.is_connected(_on_people_changed):
			var _on: int = player.tree_exiting.connect(_on_people_changed)
			_on = player.health.alive_changed.connect(_on_alive_changed.unbind(1))
	_on_alive_changed()


## Somebody died or came back: the dead push nothing.
func _on_alive_changed() -> void:
	_radii.resize(_players.size())
	for i in _players.size():
		_radii[i] = RADIUS if (_players[i] as FcPlayer).is_alive() else NOBODY


## Every prop back where the map has it: a new round, on the authority.
func reset() -> void:
	field.reset()
	was_reset.emit()


func _on_match_state(_from: int, to: int) -> void:
	if to == GSMatch.State.LIVE:
		reset()


## The game's own explosions push the props and set them off.
func _on_detonated(at: Vector3, spawn: GSWeaponSpawn) -> void:
	if spawn != null and spawn.splash_radius > 0.0 and spawn.splash_damage > 0.0:
		field.blast(at, spawn.splash_radius, spawn.splash_damage, 12.0, spawn.owner_entity)


## A prop went off: the game's own explosion, so walls stop it, armour and team rules count, and the kill is [param by]'s.
func _on_exploded(_id: int, at: Vector3, damage: float, radius: float, _force: float, by: int) -> void:
	if not field.authoritative or game.combat == null:
		return
	var combat: GSCombatManager = game.combat
	var owner_player: Variant = game.player_for(by) if by > 0 else null
	# gs-combat takes no shot from the dead, so a chain that outlives who began it is nobody's.
	var from := by if owner_player != null and owner_player.is_alive() else 0
	var spawn := _blast_spawn(at, damage, radius, from)
	spawn.damage_type = combat.damage_type(FcContent.DAMAGE_BLAST)
	var shot := GSShot.make(WEAPON, from, spawn.tick, 0)
	shot.origin = at
	shot.direction = Vector3.DOWN
	shot.damage = 0.0
	shot.damage_type = spawn.damage_type
	shot.splash_type = spawn.damage_type
	shot.splash_radius = radius
	shot.splash_damage = damage
	shot.splash_hurts_owner = true
	shot.max_range = 0.0
	shot.impacts = [at]
	shot.pellets = [shot.direction]
	# gs-combat moves a shot back to its shooter, so the shooter is said to stand here for this one (see FcProjectiles).
	var eye: Variant = null
	if from > 0 and game.projectiles != null and game.projectiles.origin_of.is_valid():
		eye = game.projectiles.origin_of.call(from)
	if eye is Vector3:
		combat.set_authoritative_origin(from, at)
	combat.resolve_shot(shot)
	if eye is Vector3:
		combat.set_authoritative_origin(from, eye)
	if game.projectiles != null:
		game.projectiles.detonated.emit(at, spawn)


func _blast_spawn(at: Vector3, damage: float, radius: float, by: int) -> GSWeaponSpawn:
	var spawn := GSWeaponSpawn.new()
	spawn.id = WEAPON
	spawn.origin = at
	spawn.splash_radius = radius
	spawn.splash_damage = damage
	spawn.owner_entity = by
	spawn.tick = maxi(0, game.current_tick())
	return spawn


## The look and the sound are the game's own explosion's. The authority's was played by [method _on_exploded].
func _draw_blast(at: Vector3, _radius: float) -> void:
	if not field.authoritative and game.projectiles != null:
		game.projectiles.detonated.emit(at, _blast_spawn(at, 0.0, 0.0, 0))

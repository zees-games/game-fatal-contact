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
## The network side ([FcNetProps]), whose sends gs-sim paces after each of the authority's steps.
var net_side: Object = null
var _gather: Object = null
var _native: Object = ClassDB.instantiate(&"GSSimFcSystems")
var _roster_generation := -1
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
	made.add_child(f)
	made.field = f
	made._native.attach_map_props(made)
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
	carry_placed()
	FcTraceMirror.hold(game.map.collision_root, field)
	if field.authoritative and GSSim.has(&"contacts"):
		_gather = ClassDB.instantiate(&"GSSimBotContacts")
		if _gather != null and not _gather.has_method(&"gather"):
			_gather = null
		elif _gather != null and _gather.has_method(&"gather_stock"):
			_gather.call(&"gather_stock", FcPlayer, GSFpsState, GSWeaponArsenal)
	GSLog.info(CHANNEL, "physics props", {"map": String(game.map.id), "props": rows.size(), "authority": field.authoritative})


## The props somebody placed in the map editor are drawn by its layer: it is given their bodies to follow, once, when it is here.
func carry_placed() -> void:
	if not _carried:
		_carried = FcMapLayer.carry_phys(field, FcPropHulls.rows_on(game.map.collision_root), String(game.map.id), field.authoritative)


## Every prop back where the map has it: a new round, on the authority.
func reset() -> void:
	field.reset()
	was_reset.emit()



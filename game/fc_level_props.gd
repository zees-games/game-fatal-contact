extends RefCounted
## Draws a level's static props again after the map editor changed which of them are physics props: one that has a body now is
## drawn on it (fc_map_props.gd), one made static again belongs to the level. Only a level with a converted world has them.

const FcPropHulls := preload("../maps/fc_prop_hulls.gd")
const _PropShadows := preload("../maps/fc_prop_shadows.gd")
const _RenderCvars := preload("fc_render_cvars.gd")
## On the level: the rows its drawing left out. [method sync] compares them with what the map's solid has now.
const ROWS := &"phys_props"
## On the world's node: its GSMapDrawnWorld (fc_render_cvars.gd's apply_world).
const WORLD := &"drawn_world"
const SLICE_MS := 4


## Brings [param level] in step with the rows [param solid] has now; nothing when they are what it was drawn with. Called
## after an editor change and once a new level is in the tree, because an edit can come while it is still being built.
static func sync(level: Variant, solid: Variant) -> void:
	if not is_instance_valid(level) or not (level as Node).is_inside_tree() or not (level as Node).has_meta(ROWS):
		return
	var drawn_rows: Array = (level as Node).get_meta(ROWS)
	var rows := FcPropHulls.rows_on(solid, drawn_rows)
	if rows == drawn_rows:
		return
	(level as Node).set_meta(ROWS, rows)
	await _redraw(level, rows)


static func _redraw(level: Node3D, rows: Array) -> void:
	var root := level.get_node_or_null(^"World") as Node3D
	if root == null or not root.has_meta(WORLD):
		return
	var drawn: Object = root.get_meta(WORLD)
	var mesh: GSMapBspMesh = drawn.get(&"world")
	var _n: int = mesh.skip_props(rows)
	var props: Node3D = await mesh.build_props_async(GSFrameSlice.new(SLICE_MS))
	# Gone meanwhile, or edited again: that edit draws them itself.
	if not is_instance_valid(root) or not root.is_inside_tree() or not is_same(level.get_meta(ROWS), rows):
		props.free()
		return
	# The culling holds the old props' nodes, so it goes first and is made again over the new ones.
	var vis: Variant = drawn.get(&"visibility")
	var culled := is_instance_valid(vis)
	if culled:
		(vis as Node).free()
		drawn.set(&"visibility", null)
	var old := root.get_node_or_null(^"Props")
	if old != null:
		old.free()
	if props.get_child_count() > 0:
		root.add_child(props)
	else:
		props.free()
	var _cut := _PropShadows.after_attach(level)
	if culled:
		_cull(level, root, drawn, mesh)


static func _cull(level: Node3D, root: Node3D, drawn: Object, mesh: GSMapBspMesh) -> void:
	var vis := GSMapVisibility.new()
	vis.name = "Visibility"
	level.add_child(vis)
	if vis.setup(mesh, root).ok:
		drawn.set(&"visibility", vis)
		_RenderCvars.apply_vis(vis)
	else:
		vis.free()

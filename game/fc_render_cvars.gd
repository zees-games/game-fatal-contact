## Client cvars for addon-side draw and tick folds: the map's per-cell world shadow casters (gs-map's GSMapWorldShadow) the held guns' one shared
## ticker (fc-weapons' AwWorldModel) and the player bodies' (gs-player-char's GSHumanoidFigure), and the input sampler's action cache
## (gs-player-controller's GSFpsSampler), and the converted map's culling (gs-map's GSMapVisibility).
extends RefCounted

## By path: an older gs-map has no world shadow fold, and then these cvars do nothing.
const WORLD_SHADOW := "res://addons/gs_map/bsp/gs_map_world_shadow.gd"

## r_world_shadow: one shadow caster per cell of world chunks instead of one per chunk.
static var world_shadow := true
## r_world_shadow_cell: the cell edge, metres.
static var world_shadow_cell := 32.0
## cl_held_central_tick: every held gun ticked from one node rather than its own _process.
## On: one engine dispatch and one loop for every held gun instead of a `_process` each, which is untimed
## per-node time (arena.pf_nodes self) that grows with the player count. 0 hands each gun its own _process back.
static var held_central_tick := true
## cl_figure_central_tick: every player body's frame (floor lift, carried pose) from gs-player-char's one ticker
## node rather than each figure's own _process (more arena.pf_nodes self). 0 hands each figure its _process back.
static var figure_central_tick := true
## cl_input_cache: the sampler resolves its action names once (and every 30 samples) rather than
## each role per sample (a has_action per role per frame). 0 restores the per-sample lookups.
static var input_cache := true
## r_vis_mode: the converted map's culling (gs-map's GSMapVisibility: BSP PVS per camera cluster plus the baked
## occluder mesh). both (the default), pvs, occluders or off; off draws every world chunk and prop. Applies at once.
static var vis_mode := "both"

## The group every drawn map's GSMapVisibility joins (fc_bsp_map.gd), so r_vis_mode reaches the map in play.
const VIS_GROUP := &"fc_map_visibility"


## Pushes every value at its addon. Safe to call again; a map already drawn keeps its casters.
static func apply() -> void:
	var shadow := _world_shadow_script()
	if shadow != null:
		shadow.call(&"configure", world_shadow, world_shadow_cell)
	if (AwWorldModel as Script).get(&"central_tick") != null:
		(AwWorldModel as Script).set(&"central_tick", held_central_tick)
	if (GSHumanoidFigure as Script).get(&"central_tick") != null:
		(GSHumanoidFigure as Script).set(&"central_tick", figure_central_tick)
	if (GSFpsSampler as Script).get(&"cache_actions") != null:
		(GSFpsSampler as Script).set(&"cache_actions", input_cache)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		for vis: Node in tree.get_nodes_in_group(VIS_GROUP):
			apply_vis(vis as GSMapVisibility)


## Puts a drawn world's culling node (null headless or for a pack without visibility data) under r_vis_mode.
static func apply_world(world: Object) -> void:
	if world != null:
		apply_vis(world.get(&"visibility") as GSMapVisibility)
		var root: Variant = world.get(&"root")
		if is_instance_valid(root):
			(root as Node).set_meta(&"drawn_world", world)  # fc_level_props.gd draws its props again after an edit


## Sets r_vis_mode from a command-line value; anything that is not one of its modes leaves it as it was.
static func set_vis_mode(value: Variant) -> void:
	var text := str(value).strip_edges().to_lower()
	vis_mode = text if GSMapVisibility.MODE_NAMES.has(text) else vis_mode


## Joins [param vis] (a drawn map's culling node, or null when the map has none) to [constant VIS_GROUP] and sets r_vis_mode on it.
static func apply_vis(vis: GSMapVisibility) -> void:
	if vis == null:
		return
	if not vis.is_in_group(VIS_GROUP):
		vis.add_to_group(VIS_GROUP)
	var want := GSMapVisibility.parse_mode(vis_mode)
	if vis.mode != want:
		vis.set_mode(want)


## What culls the map in play, for the profiler's context and the map load's log line; 0 triangles and clusters without a culling node.
static func culling_state(viewport: Viewport) -> Dictionary:
	var out := {"r_vis_mode": vis_mode, "occlusion_culling": viewport != null and viewport.use_occlusion_culling, "occluder_triangles": 0, "pvs_clusters": 0}
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		for node: Node in tree.get_nodes_in_group(VIS_GROUP):
			var seen: Dictionary = (node as GSMapVisibility).describe()
			out["occluder_triangles"] = seen["occluder_triangles"]
			out["pvs_clusters"] = seen["clusters"]
	return out


static func add_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"r_world_shadow", "1 casts the map's world shadows from one mesh per cell of chunks (fewer shadow draws); 0 one per chunk. Takes effect on the next map.",
		func() -> Variant: return 1 if world_shadow else 0,
		func(v: Variant) -> Variant:
			world_shadow = str(v).strip_edges() != "0"
			apply()
			return GSResult.success(1 if world_shadow else 0)
	)
	local.add_var(&"r_world_shadow_cell", "Edge of a world shadow cell, metres (32 is the default). Takes effect on the next map.",
		func() -> Variant: return world_shadow_cell,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() <= 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "r_world_shadow_cell takes metres above 0")
			world_shadow_cell = text.to_float()
			apply()
			return GSResult.success(world_shadow_cell)
	)
	local.add_var(&"cl_held_central_tick", "1 ticks every player's held gun from one node; 0 lets each gun run its own frame.",
		func() -> Variant: return 1 if held_central_tick else 0,
		func(v: Variant) -> Variant:
			held_central_tick = str(v).strip_edges() != "0"
			apply()
			return GSResult.success(1 if held_central_tick else 0)
	)
	local.add_var(&"cl_figure_central_tick", "1 runs every player body's frame from one node; 0 lets each body run its own frame.",
		func() -> Variant: return 1 if figure_central_tick else 0,
		func(v: Variant) -> Variant:
			figure_central_tick = str(v).strip_edges() != "0"
			apply()
			return GSResult.success(1 if figure_central_tick else 0)
	)
	local.add_var(&"cl_input_cache", "1 resolves the input action names once rather than per sample; 0 looks each role up every sample.",
		func() -> Variant: return 1 if input_cache else 0,
		func(v: Variant) -> Variant:
			input_cache = str(v).strip_edges() != "0"
			apply()
			return GSResult.success(1 if input_cache else 0)
	)
	local.add_var(&"r_vis_mode", "The map's culling: both (BSP PVS and baked occluders, the default), pvs, occluders, or off (draw the whole map). Applies at once.",
		func() -> Variant: return vis_mode,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges().to_lower()
			if not GSMapVisibility.MODE_NAMES.has(text):
				return GSResult.fail(GSError.CODE_INVALID, "r_vis_mode takes both, pvs, occluders or off")
			vis_mode = text
			apply()
			return GSResult.success(vis_mode)
	)


static func _world_shadow_script() -> Script:
	if not ResourceLoader.exists(WORLD_SHADOW):
		return null
	return load(WORLD_SHADOW) as Script


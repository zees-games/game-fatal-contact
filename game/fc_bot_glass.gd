extends RefCounted
## Bots and the breakable panes of a converted map. The bake sees a pane as a wall, so a room whose way out is a window was
## an island of its own: the edge search looks through weak panes ([method weak_pane_bodies]), and a bot pressed against one breaks it
## ([method unstick]) where a player would shoot it.

const PANE_GROUP := &"gs_map_glass"
## The strongest pane that counts as a way, and how far from a bot's middle one is in its reach.
const WEAK_HEALTH := 100.0
const REACH := Vector3(2.0, 1.8, 2.0)
const MIDDLE := Vector3(0.0, 0.95, 0.0)


# hot-script: rules asked at the nav bake and by a stranded bot
static func weak(pane: Object) -> bool:
	var glass := pane as GSMapGlass
	return glass != null and not glass.is_broken() and glass.health > 0.0 and glass.health <= WEAK_HEALTH


## The bodies of every weak pane in [param tree].
# hot-script: rules read once per nav bake
static func weak_pane_bodies(tree: SceneTree) -> Array[RID]:
	var out: Array[RID] = []  # perf-lint: allow alloc once per nav bake
	for pane: Node in tree.get_nodes_in_group(PANE_GROUP):  # perf-lint: allow node_lookup once per nav bake
		if weak(pane):
			out.append((pane as GSMapGlass).get_rid())
	return out


## A bot reports itself stranded (seconds of pushing, rarely): breaks a weak pane in its reach, or sends it back to a spawn.
# hot-script: rules a bot reports itself stranded, after seconds of pushing
static func unstick(game: Object, id: int) -> void:
	var player: Node3D = game.call(&"player_for", id)  # perf-lint: allow dynamic_call a stranded bot, rare
	if player == null:
		return
	if not _break_near(player):
		game.call(&"respawn_player", id)  # perf-lint: allow dynamic_call a stranded bot, rare


## [param player] is an fc_player.gd; naming it here would close a preload circle through the bots' world.
# hot-script: rules one box query when a bot is stranded
static func _break_near(player: Node3D) -> bool:
	if not player.is_inside_tree():
		return false
	var box := BoxShape3D.new()  # perf-lint: allow alloc a stranded bot, rare
	box.size = REACH
	var query := PhysicsShapeQueryParameters3D.new()  # perf-lint: allow alloc a stranded bot, rare
	query.shape = box
	var at: Vector3 = player.get(&"controller").state.position  # perf-lint: allow dynamic_call a stranded bot, rare
	query.transform = Transform3D(Basis.IDENTITY, at + MIDDLE)
	query.collision_mask = 0xFFFFFFFF
	for hit: Dictionary in player.get_world_3d().direct_space_state.intersect_shape(query, 32):  # perf-lint: allow singleton_lookup a stranded bot, rare
		var pane := hit["collider"] as GSMapGlass
		if weak(pane) and pane.shot(WEAK_HEALTH, pane.global_position, Vector3.ZERO, player):
			return true
	return false

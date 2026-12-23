extends RefCounted

## One AVATARPOP line a frame: the bot's node and figure height against the floor under them and the lower boot, so a vertical pop or floating boots is a
## number, and a jump or a stair is told apart from a drawing fault. Metres.
static func line(client: Node, world: World3D, item: String, body: String, i: int, bot: Node) -> void:
	var fig: Variant = bot.get(&"figure") if bot != null and is_instance_valid(bot) else null
	if fig == null:
		return
	var at: Vector3 = (bot as Node3D).global_position
	var ray := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.6, at + Vector3.DOWN * 4.0, client._level_mask())
	var hit: Dictionary = world.direct_space_state.intersect_ray(ray)
	var sk: Skeleton3D = fig.skeleton()
	var boot := INF
	var shoe := INF
	for side in ["L", "R"]:
		var lower := sk.find_bone("LowerLeg." + side)
		var foot := sk.find_bone("Foot." + side)
		if lower < 0 or foot < 0:
			return
		var ankle: Vector3 = sk.global_transform * sk.get_bone_global_pose(lower) * (sk.get_bone_global_rest(lower).affine_inverse() * sk.get_bone_global_rest(foot).origin)
		boot = minf(boot, ankle.y)
		# The shoe is skinned to the Foot bone, an IK control off the root: it can sit apart from the shin's end.
		shoe = minf(shoe, (sk.global_transform * sk.get_bone_global_pose(foot).origin).y)
	var state: Variant = bot.controller.state
	print("AVATARPOP " + JSON.stringify({"item": item, "body": body, "i": i, "bot": str(bot.name), "t": Time.get_ticks_msec(),
		"x": snappedf(at.x, 0.01), "y": snappedf(at.y, 0.001), "z": snappedf(at.z, 0.01), "fig_y": snappedf((fig as Node3D).global_position.y - at.y, 0.001),
		"floor": snappedf(at.y - (hit["position"] as Vector3).y, 0.001) if not hit.is_empty() else -99.0, "boot": snappedf(boot - at.y, 0.001), "shoe": snappedf(shoe - at.y, 0.001),
		"grounded": state.is_grounded(), "vy": snappedf(state.velocity.y, 0.01), "clip": str(fig.get(&"clip"))}))

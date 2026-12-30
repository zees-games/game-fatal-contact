## The spawn bubble rows of headless_killcam: a shielded bot, presented as a frame would present it.
extends RefCounted


## Makes `p` protected and draws its bubble, and says whether it then shows on the live camera.
static func dress(p: Object, tick: int, tree: SceneTree) -> bool:
	p.health.invulnerable_until_tick = tick + 1000000
	presented(p)
	await tree.process_frame
	return presented(p)


static func shows(p: Object) -> bool:
	return p.protection_bubble != null and p.protection_bubble.is_visible_in_tree()


## Presents a protected, living body's bubble, and says whether it then draws.
static func presented(p: Object) -> bool:
	p.protected_view = true
	var drawn := GSFpsState.new()
	drawn.position = p.global_position
	p._present_tail(0.0, drawn)
	return shows(p)

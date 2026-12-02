extends RefCounted
## Keeps spawn points a player cannot start in out of a free-for-all map (nightly fc-ffa-gungame-spawn-audit-1).

const FcPlayer := preload("fc_player.gd")
const FcSpawnGenerate := preload("fc_spawn_generate.gd")
const FcSpawnFacing := preload("fc_spawn_facing.gd")

## Fewest authored points a free-for-all map keeps after dropping the unusable ones; a bare map is topped up by generation instead.
const MIN_POINTS := 2


## The map's points without those a player cannot start in, or all of them in a team mode or when too few would be left.
static func usable_points(game: Node, points: Array) -> Array:
	var trace: GSTrace = game.combat.trace if game.combat != null else null

	if trace == null or (game.mode != null and game.mode.is_team_mode()):
		return points

	var usable: Array = []

	for p: Object in points:
		if not unusable(trace, p.spawn_transform().origin):
			usable.append(p)

	return usable if usable.size() >= MIN_POINTS else points


## Inside geometry, hanging with no floor under the feet, or with no [constant FcSpawnFacing.NEAR] metres of room in any direction.
static func unusable(trace: GSTrace, at: Vector3) -> bool:
	if FcSpawnGenerate.embedded(trace, at) or not trace.ray(at + Vector3(0.0, 0.3, 0.0), Vector3.DOWN, 1.5).ok():
		return true

	return FcSpawnFacing.cramped(trace, at, FcPlayer.eye_height())


## The floor is searched when the map loads, before its props and mechanics stand in it: once, at the first spawn, a made site that ended up inside geometry goes. False when there is no trace yet.
static func prune_generated(spawns: GSSpawnDirector, game: Node) -> bool:
	var trace: GSTrace = game.combat.trace if game.combat != null else null

	if trace == null:
		return false

	var made: Array[GSSpawnSite] = spawns.sites()

	for site in made:
		if site.source == &"generated" and FcSpawnGenerate.embedded(trace, site.position):
			var _gone := spawns.remove_site(site.id)

	return true


## A memory as long as the map has sites vetoes every one and the last pick repeats: remember at most half of them.
static func cap_memory(spawns: GSSpawnDirector) -> void:
	spawns.rules.scatter_recent = mini(spawns.rules.scatter_recent, maxi(1, spawns.sites().size() / 2))

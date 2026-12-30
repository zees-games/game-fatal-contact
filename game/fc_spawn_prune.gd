extends RefCounted
## Keeps spawn points a player cannot start in out of a free-for-all map (nightly fc-ffa-gungame-spawn-audit-1).

const FcPlayer := preload("fc_player.gd")
const FcSpawnGenerate := preload("fc_spawn_generate.gd")
const FcSpawnFacing := preload("fc_spawn_facing.gd")

## The map's points without those a player cannot start in, or all of them in a team mode or when [param keep_all]. A map left with too few is topped up by generation (the director's when_few), so an unusable authored point is never kept to fill the count.
static func usable_points(game: Node, points: Array, keep_all := false, settings := {}) -> Array:
	var trace: GSTrace = game.combat.trace if game.combat != null else null

	if keep_all or trace == null or (game.mode != null and game.mode.is_team_mode()):
		return points

	var usable: Array = []

	for p: Object in points:
		if not unusable(trace, settle_site(trace, p.spawn_transform().origin, float(settings.get("site_settle", 0.0)))):
			usable.append(p)

	return usable


## [param point]'s spawn transform with its origin seated by [method settle], at the reach in [param settings]'s `site_settle`.
# hot-script: rules read once per authored point when the map's spawns are listed, not per tick
static func seat(game: Node, point: Object, settings: Dictionary) -> Transform3D:
	var at: Transform3D = point.spawn_transform()
	at.origin = settle_site(game.combat.trace if game.combat != null else null, at.origin, float(settings.get("site_settle", 0.0)))
	return at


## Where a player authored at [param at] stands: a Source spawn is a point the player drops from (the TF2 spawns of ctf-cruise-b3a hang 0.91 m over the floor, under a 1.68 m ceiling), so a point whose column is blocked is seated on the floor up to [param reach] metres below when that frees it. [param at] itself when it is not blocked, when there is no such floor or [param reach] is 0 (off).
# hot-script: rules read once per authored point when the map's spawns are listed, not per tick
static func settle_site(trace: GSTrace, at: Vector3, reach: float) -> Vector3:
	if trace == null or reach <= 0.0 or not FcSpawnGenerate.embedded(trace, at):
		return at

	var hit := trace.ray(at + Vector3(0.0, 0.05, 0.0), Vector3.DOWN, reach + 0.05)

	if hit.ok() and hit.point.y < at.y:
		var seated := Vector3(at.x, hit.point.y, at.z)

		if not FcSpawnGenerate.embedded(trace, seated):
			return seated

	return at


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

	# A copy: sites() is the director's own list, and removing from it while walking it skips the site after each one removed.
	var made: Array[GSSpawnSite] = spawns.sites().duplicate()

	for site in made:
		if site.source == &"generated" and FcSpawnGenerate.embedded(trace, site.position):
			var _gone := spawns.remove_site(site.id)

	return true


## A memory as long as the map has sites vetoes every one and the last pick repeats: remember at most half of them.
static func cap_memory(spawns: GSSpawnDirector) -> void:
	spawns.rules.scatter_recent = mini(spawns.rules.scatter_recent, maxi(1, spawns.sites().size() / 2))

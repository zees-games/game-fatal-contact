extends RefCounted
## The spawn sites a crowded map lacks, found on the floor players can walk to, and the settings that ask for them.

const CHANNEL := "fc_spawn_generate"
## The defaults, under `FcPlayerStack.spawn_settings`: `sites_per_player` spawn sites planned for each of `plan_players` players (0 turns generating off and keeps the old fixed top-up of 16 when a map has fewer), `site_clearance` free metres round a site, `site_open` metres a site must see across.
const DEFAULTS := {"sites_per_player": 5.0, "plan_players": 16.0, "site_clearance": 1.0, "site_open": 4.0}


## The sites in all a map should reach (0 when generating is off).
static func target(settings: Dictionary) -> int:
	return int(ceil(maxf(float(settings["sites_per_player"]), 0.0) * maxf(float(settings["plan_players"]), 0.0)))


## Up to `count` sites away from `existing` and from each other, grounded and walkable, clear of walls and hurt volumes, facing open space.
static func sites(game: Object, count: int, settings: Dictionary, existing: Array[Vector3]) -> Array[GSSpawnSite]:
	var trace: GSTrace = game.combat.trace if game != null and game.combat != null else null

	if trace == null or game.map == null:
		return []

	var ray := func(from: Vector3, to: Vector3) -> Dictionary:
		var span := to - from
		var length := span.length()
		if length < 0.01:
			return {}
		var hit := trace.ray(from, span / length, length)
		return {"position": hit.point, "normal": hit.normal} if hit.ok() else {}
	var walk := GSSpawnWalkableFloor.new()
	walk.clearance = float(settings["site_clearance"])
	walk.open_min = float(settings["site_open"])
	walk.hazard_fn = func(at: Vector3) -> bool: return _hazard(game.map, at, walk.clearance)
	var made := walk.sample(game.map.bounds, count, existing, ray)
	GSLog.debug(CHANNEL, "generated spawn sites", {"asked": count, "made": made.size(), "map": String(game.map.id)})  # perf-lint: allow alloc

	return made


static func _hazard(map: Object, at: Vector3, margin: float) -> bool:
	var mech: Object = map.get("mechanics")

	if mech == null:
		return false

	for list: Array in [mech.get("hurt"), mech.get("pushes")]:
		for v: Dictionary in list:
			if (v["box"] as AABB).grow(margin).has_point(at + Vector3(0.0, 0.9, 0.0)):
				return true

	return false

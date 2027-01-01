extends RefCounted
## The spawn sites a crowded map lacks, found on the floor players can walk to, and the settings that ask for them.

const CHANNEL := "fc_spawn_generate"
## Metres of free column above a baked site.
const BODY_RADIUS := 0.35
const STAND_HEIGHT := 1.8
## The defaults, under `FcPlayerStack.spawn_settings`: `sites_per_player` spawn sites planned for each of `plan_players` players (0 turns generating off and keeps the old fixed top-up of 16 when a map has fewer), `site_clearance` free metres round a site, `site_open` metres a site must see across, `site_settle` metres an authored point is dropped to the floor (0 off).
const DEFAULTS := {"sites_per_player": 5.0, "plan_players": 16.0, "site_clearance": 1.0, "site_open": 4.0, "site_settle": 1.5}


## The sites in all a map should reach (0 when generating is off).
static func target(settings: Dictionary) -> int:
	return int(ceil(maxf(float(settings["sites_per_player"]), 0.0) * maxf(float(settings["plan_players"]), 0.0)))


## Up to `count` of the sites the converter baked into the map (`ffa_spawns`), each clear of hurt volumes (the converter cannot see the mechanics). Empty for a map baked without them; [method sites] then finds them all at load.
# hot-script: rules runs when maps are listed, built, baked or loaded. Per-tick work here: WRITE IT IN RUST.
static func baked(game: Object, count: int, settings: Dictionary) -> Array[GSSpawnSite]:
	var out: Array[GSSpawnSite] = []
	var map: Object = game.map if game != null else null

	if map == null or count <= 0:
		return out

	var margin := float(settings["site_clearance"])
	var trace: GSTrace = game.combat.trace if game.combat != null else null

	for at: Transform3D in map.ffa_spawns:
		if out.size() >= count:
			break

		# The converter sees the hulls but not props or mechanics: a standing player's column must be free, and the floor where it was baked.
		if _hazard(map, at.origin, margin) or (trace != null and (not _stands(trace, at.origin) or embedded(trace, at.origin))):
			continue

		out.append(GSSpawnSite.point(StringName("bake_%d" % out.size()), at.origin, at.basis.get_euler().y))

	return out


## The baked sites, then a search at load for what they lack.
static func fill(game: Object, count: int, settings: Dictionary, existing: Array[Vector3]) -> Array[GSSpawnSite]:
	var made := baked(game, count, settings)

	for site in made:
		existing.append(site.position)

	if made.size() < count:
		made.append_array(sites(game, count - made.size(), settings, existing))

	return made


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
	var clearance := float(settings["site_clearance"])
	var map: Object = game.map
	walk.clearance = clearance
	walk.open_min = float(settings["site_open"])
	# Capture the map and the margin, never `walk` or `game`: a lambda that holds the object holding it is a reference cycle that outlives the game.
	walk.hazard_fn = func(at: Vector3) -> bool: return _hazard(map, at, clearance)  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
	var made: Array[GSSpawnSite] = []
	for site in walk.sample(game.map.bounds, count, existing, ray):
		if not embedded(trace, site.position):
			made.append(site)
	GSLog.debug(CHANNEL, "generated spawn sites", {"asked": count, "made": made.size(), "map": String(game.map.id)})  # perf-lint: allow alloc

	return made


## Geometry round a standing body: the column above is blocked, or two of eight body-height rays end inside the radius.
static func embedded(trace: GSTrace, at: Vector3) -> bool:
	if trace == null:
		return false
	if trace.ray(at + Vector3(0.0, 0.1, 0.0), Vector3.UP, 1.7).ok():
		return true
	var close := 0
	for k in 8:
		var a := TAU * float(k) / 8.0
		if trace.ray(at + Vector3(0.0, 0.9, 0.0), Vector3(cos(a), 0.0, sin(a)), BODY_RADIUS).ok():
			close += 1
	return close >= 2


# hot-script: rules runs when maps are listed, built, baked or loaded. Per-tick work here: WRITE IT IN RUST.
static func _stands(trace: GSTrace, at: Vector3) -> bool:
	var up := trace.ray(at + Vector3(0.0, 0.1, 0.0), Vector3.UP, STAND_HEIGHT)

	if up.ok():
		return false

	var down := trace.ray(at + Vector3(0.0, 0.5, 0.0), Vector3.DOWN, 1.0)

	return down.ok() and absf(down.point.y - at.y) <= 0.5


static func _hazard(map: Object, at: Vector3, margin: float) -> bool:
	var mech: Object = map.get("mechanics")

	if mech == null:
		return false

	for list: Array in [mech.get("hurt"), mech.get("pushes")]:
		for v: Dictionary in list:
			if (v["box"] as AABB).grow(margin).has_point(at + Vector3(0.0, 0.9, 0.0)):
				return true

	return false

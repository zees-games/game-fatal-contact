extends RefCounted

## Maps copied in by hand: a raw convert folder under `res://addons/maps/<map>/` or `user://maps/<map>/`, listed by gs-map's [code]GSMapLocalMaps[/code] as `<name>_local`. Solo only: the catalogue lists them when [code]FcMaps.list_local[/code] is on
## (a solo client and its sim host), and no server rotation, vote or pack ever names one. The folder is gs-map's own mesh format, not the legacy manifest [code]FcImportedMaps[/code] reads, so the map's
## spawns, bounds and solid come from the mesh here and its drawing from [code]FcBspMap.world_prefix[/code], which answers a local id with its folder.

const CHANNEL := "arena.maps"
## The gs-map API level with `watch_drops`, `accept_dropped`, zips and `is_original`.
const DROP_LEVEL := 24

## The one mesh kept, `{prefix, version, mesh}`: the map being loaded. Its solid, spawns and drawing read the same copy.
static var _kept: Dictionary = {}
## prefix -> {version, bounds, spawns}: all a listing needs. The meshes behind it are dropped, since keeping one per
## local map was 3.7 GB in the sim host on a machine with 127 of them.
static var _rows: Dictionary = {}


## Whether [param id] names a local copy (it ends in [code]GSMapLocalMaps.ID_SUFFIX[/code]).
static func is_local(id: StringName) -> bool:
	return String(id).ends_with(GSMapLocalMaps.ID_SUFFIX)


## Every local map's entry found now, sorted by id: one scan of the folders, where [method entry] scans them all per map.
static func entries() -> Array[Dictionary]:
	return GSMapLocalMaps.scan()


## Whether local map [param id] is an internal original pack (`<map>_orig_local`), drawn with the map's own textures.
## Never true for a shipped or delivered id, so original textures never leave this machine.
static func is_original(id: StringName) -> bool:
	if not is_local(id) or not can_drop():
		return false
	var local_maps: Object = GSMapLocalMaps  # API 24 by name: a call on the class itself does not parse
	return bool(local_maps.call(&"is_original", {"name": String(id).trim_suffix(GSMapLocalMaps.ID_SUFFIX)}))


## Whether the host's gs-map has drops, zips and `_orig` (API 24). The live web shell pins gs-map 23 (fc-publish-blocked-1),
## so the floor stays 23 and the API 24 calls go through `call()`, which parses on an older host; remove when the oldest shell is 24.
static func can_drop() -> bool:
	return GSAddonApi.build_level("gs_map") >= DROP_LEVEL


## The entry for [param id], or empty.
static func entry(id: StringName) -> Dictionary:
	return GSMapLocalMaps.find(id) if is_local(id) else {}


## The mesh prefix of local map [param id] when it lives in [param map_dir], else empty.
static func prefix_in(id: String, map_dir: String) -> String:
	if map_dir.is_empty() or not is_local(StringName(id)):
		return ""
	var prefix := map_dir.path_join(id.trim_suffix(GSMapLocalMaps.ID_SUFFIX))
	return prefix if FileAccess.file_exists(prefix + ".json") and FileAccess.file_exists(prefix + ".bin") else ""


## The read mesh of [param found], or null when it does not load (gs-map logs why). Kept until another map's is read.
static func mesh(found: Dictionary) -> GSMapBspMesh:
	var version := GSMapLocalMaps.version_of(found)
	var held := _held(found, version)
	if held != null:
		return held
	var opened := GSMapLocalMaps.open(found)
	if not opened.ok:
		return null
	_kept = {"prefix": str(found.get("prefix", "")), "version": version, "mesh": opened.value}
	return opened.value


static func _held(found: Dictionary, version: String) -> GSMapBspMesh:
	if _kept.is_empty() or str(_kept["prefix"]) != str(found.get("prefix", "")) or str(_kept["version"]) != version:
		return null
	return _kept["mesh"]


## The `{version, bounds, spawns}` of [param found], or empty when it does not load. [param keep] holds its mesh, for a
## map about to be played; a listing's is kept nowhere (gs-map's own cache would hold the last 24).
static func row(found: Dictionary, keep: bool = false) -> Dictionary:
	if keep and mesh(found) == null:
		return {}
	var prefix := str(found.get("prefix", ""))
	var version := GSMapLocalMaps.version_of(found)
	var cached: Dictionary = _rows.get(prefix, {})
	if not cached.is_empty() and str(cached["version"]) == version:
		return cached
	var got := _held(found, version)
	if got == null:
		var caching := GSMapBspMesh.cache_meshes
		GSMapBspMesh.cache_meshes = false
		var opened := GSMapLocalMaps.open(found)
		GSMapBspMesh.cache_meshes = caching
		if not opened.ok:
			return {}
		got = opened.value
	_rows[prefix] = {"version": version, "bounds": bounds_of(got), "spawns": spawns_of(got)}
	return _rows[prefix]


## A listing's `{version, bounds, spawns, doc}` for [param found], from its manifest alone ([code]bounds[/code] boxes the spawns);
## empty for an unreadable manifest or a missing .bin; no spawns falls back to [method row]. Opening every mesh here
## held a solo server's boot past its limit with 152 maps.
static func listing(found: Dictionary) -> Dictionary:
	var prefix := str(found.get("prefix", ""))
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".json"))
	if not parsed is Dictionary:
		GSLog.warn(CHANNEL, "a local map's manifest does not parse", {"prefix": prefix})
		return {}
	var doc: Dictionary = parsed
	var format := str(doc.get("format", ""))
	if (format != GSMapBspMesh.FORMAT and format != GSMapBspMesh.LEGACY_FORMAT) or int(doc.get("version", 0)) > GSMapBspMesh.VERSION:
		GSLog.warn(CHANNEL, "a local map's manifest is not one this build reads", {"prefix": prefix, "format": format})
		return {}
	if not FileAccess.file_exists(prefix + ".bin"):
		return {}
	# A mesh with only its manifest: `spawns` reads nothing else of one unless it has to generate a start.
	var spots: Array = doc.get("spawns", [])
	if not spots.any(func(s: Variant) -> bool: return s is Dictionary and (s as Dictionary).get("at") is Array and ((s as Dictionary)["at"] as Array).size() >= 3):
		var full := row(found).duplicate()
		if not full.is_empty():
			full["doc"] = doc
		return full
	var bare := GSMapBspMesh.new()
	bare.manifest = doc
	bare.source_path = prefix
	var starts := spawns_of(bare)
	var box := AABB((starts[0]["at"] as Transform3D).origin, Vector3.ZERO)
	for spot in starts:
		box = box.expand((spot["at"] as Transform3D).origin)
	return {"version": GSMapLocalMaps.version_of(found), "bounds": box, "spawns": starts, "doc": doc}


## The space the world's solid hulls fill, in metres.
static func bounds_of(got: GSMapBspMesh) -> AABB:
	var box := AABB()
	var first := true
	var origin := got.model_origin(GSMapBspMesh.WORLD)
	for hull: Dictionary in got.hull_shapes(GSMapBspMesh.WORLD):
		for p in (hull["shape"] as ConvexPolygonShape3D).points:
			if first:
				box = AABB(p + origin, Vector3.ZERO)
				first = false
			else:
				box = box.expand(p + origin)
	return box


## The start points as transforms with their tags: `{at, tag}` each, a tag of "" for a spot any side may use.
static func spawns_of(got: GSMapBspMesh) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for spot: Dictionary in GSMapLocalMaps.spawns(got):
		var team := str(spot["team"])
		out.append({
			"at": Transform3D(Basis(Vector3.UP, deg_to_rad(float(spot["yaw"]))), spot["origin"]),
			"tag": "" if team == "any" else team,
		})
	return out


## The world's solid: one body with every player-solid hull of the world model plus the solid props, mask 0 like
## the legacy solid ([code]FcBspMap.build_collision[/code]). Doors and lifts are the drawn world's movers.
static func build_collision(prefix: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "ImportedSolid"
	body.collision_mask = 0
	var found := GSMapLocalMaps.entry_at(prefix.get_base_dir())
	var got := mesh(found) if not found.is_empty() else null
	if got == null:
		GSLog.error(CHANNEL, "a local map's solid is missing", {"prefix": prefix})
		return body
	var origin := got.model_origin(GSMapBspMesh.WORLD)
	for hull: Dictionary in got.hull_shapes(GSMapBspMesh.WORLD):
		var shape := CollisionShape3D.new()
		shape.shape = hull["shape"]
		shape.position = origin
		# The converter's surface word, where the map has one, for footsteps and grenade knocks.
		if shape.shape.has_meta(&"surface"):
			shape.set_meta(&"surface", shape.shape.get_meta(&"surface"))
		body.add_child(shape)
	var props := got.build_prop_collision()
	if props != null:
		props.collision_mask = 0
		body.add_child(props)
	return body

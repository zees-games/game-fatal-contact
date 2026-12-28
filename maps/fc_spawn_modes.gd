extends RefCounted

## Drops the spawns a map's world doc keeps out of the mode being played.
## A team spawn the mapper starts disabled belongs to a later stage: a team mode keeps it, and the map's own logic switches it.

const CHANNEL := "arena.spawn_modes"
## The shared rule. Loaded by path so an older gs-spawn without the editor leaves spawns unfiltered.
const DOC_SCRIPT := "res://addons/gs_spawn/edit/gs_spawn_world_doc.gd"
const MATCH_METRES := 0.25
const MATCH_RISE := 2.0


## The world doc's spawn records for [param map], or an empty list when it has none.
static func world_spawns_of(map: Object, world_prefix: String) -> Array:
	if map == null or world_prefix.is_empty():
		return []
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(world_prefix + ".json"))
	if not doc is Dictionary:
		return []
	var spawns: Variant = (doc as Dictionary).get("spawns", [])
	return spawns if spawns is Array else []


## Removes from [param map] the spawns [param records] keep out of [param mode]; returns how many went. [param teams]: a team mode.
static func apply(map: Object, mode: String, records: Array, teams := false) -> int:
	if map == null or mode.is_empty() or records.is_empty() or not _any_tagged(records):
		return 0
	if not ResourceLoader.exists(DOC_SCRIPT):
		GSLog.warn(CHANNEL, "spawn mode tags ignored: this gs-spawn has no GSSpawnWorldDoc", {"mode": mode})
		return 0
	var doc_script: Variant = load(DOC_SCRIPT)
	var spawns: Array[Transform3D] = map.get("spawns")
	var drop: Array[int] = []
	for index in range(spawns.size()):
		var record := _record_at(records, spawns[index].origin)
		if teams and record.get("classname") == "info_player_teamspawn" and not record.has("modes"):
			continue
		if not record.is_empty() and not bool(doc_script.in_mode(record, mode)):
			drop.append(index)
	if drop.is_empty():
		return 0
	if drop.size() == spawns.size():
		GSLog.warn(CHANNEL, "every spawn is tagged out of this mode; keeping them all", {
			"map": str(map.get("id")), "mode": mode, "spawns": spawns.size()
		})
		return 0
	var tags: PackedStringArray = map.get("spawn_tags")
	drop.reverse()
	for index in drop:
		spawns.remove_at(index)
		if index < tags.size():
			tags.remove_at(index)
	map.set("spawn_tags", tags)
	return drop.size()


static func _any_tagged(records: Array) -> bool:
	for v: Variant in records:
		if v is Dictionary and ((v as Dictionary).has("modes") or bool((v as Dictionary).get("disabled", false))):
			return true
	return false


## The record standing at [param at], nearest first, or {}.
static func _record_at(records: Array, at: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var best_d := MATCH_METRES * MATCH_METRES
	for v: Variant in records:
		if not v is Dictionary:
			continue
		var rec: Dictionary = v
		var p: Variant = rec.get("at", null)
		if not p is Array or (p as Array).size() < 3:
			continue
		var pos := Vector3(float(p[0]), float(p[1]), float(p[2]))
		var rise := at.y - pos.y
		if rise < -MATCH_METRES or rise > MATCH_RISE:
			continue
		var d := Vector2(at.x - pos.x, at.z - pos.z).length_squared()
		if d <= best_d:
			best_d = d
			best = rec
	return best


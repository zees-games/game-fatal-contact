extends RefCounted

## Which of the modes a converted map lists it can really play, read off its manifest alone (no mesh, no
## match): a listed objective mode whose objectives the converted map cannot reach is refused with a reason.
## The catalogue stores the refusals in `def.meta.unplayable` (`FcMaps.supports_mode`), so the M menu, the
## vote and the director never offer them; `headless_map_modes` prints the map x mode matrix and trigger audit.

## An objective this far above the highest spawn (source units, about 19 m) is not walked to.
const GATED_RISE_UNITS := 1000.0

## A hurt volume dealing this much a hit kills whoever stands on an objective inside it.
const KILLING_DAMAGE := 100.0

## Objective modes and what each needs from the manifest.
const MIN_CONTROL_POINTS := 2


## Mode id -> why the map cannot play it, for every mode [param doc] lists that its objectives do not support.
## Two causes, both from the converted data, never the map's id:
## - the objective sits [constant GATED_RISE_UNITS] above every spawn on a map whose way up was a `trigger_teleport`
##   switched on by map logic the converter does not run (`not_run.switched_off`): cp-balloon-race's balloons. Its team
##   teleports (`team` red or blue, aimed at a balloon) are enabled by logic_relay, math_counter and logic_case capture
##   logic that neither the converter nor Fatal Contact runs, so honouring them would be a guess: the map stays refused.
##   A teleport aimed at a spawn is not a way up: it is `not_run.spawn_staging` (wn71's respawn pads), never travel;
## - the objective sits inside a hurt volume that kills ([constant KILLING_DAMAGE]).
static func unplayable(doc: Dictionary) -> Dictionary:
	var out := {}
	var listed: Array = doc.get("modes", [])
	if listed.has("cp"):
		var reachable := 0
		var why: PackedStringArray = []
		for cp: Variant in doc.get("control_points", []):
			var reason := _blocked(doc, (cp as Dictionary).get("origin", [0, 0, 0]))
			if reason == "":
				reachable += 1
			else:
				why.append("%s %s" % [str((cp as Dictionary).get("name", "point")), reason])
		if reachable < MIN_CONTROL_POINTS:
			out["cp"] = "%d of %d control points reachable (%s)" % [reachable, (doc.get("control_points", []) as Array).size(), "; ".join(why)]
	if listed.has("ctf"):
		var teams := {}
		var why: PackedStringArray = []
		for flag: Variant in doc.get("flag_spawns", []):
			var reason := _blocked(doc, (flag as Dictionary).get("origin", [0, 0, 0]))
			if reason == "":
				teams[str((flag as Dictionary).get("team", ""))] = true
			else:
				why.append("%s flag %s" % [str((flag as Dictionary).get("team", "")), reason])
		if teams.size() < 2:
			out["ctf"] = "%d of 2 flag homes reachable%s" % [teams.size(), (" (%s)" % "; ".join(why)) if not why.is_empty() else ""]
	return out


## Why a player cannot stand at [param origin] (manifest units, Godot axes), or "".
static func _blocked(doc: Dictionary, origin: Variant) -> String:
	var at := _vec(origin)
	if switched_off_teleports(doc) > 0:
		var rise := at.y - top_spawn_height(doc)
		if rise > GATED_RISE_UNITS:
			return "is %.0f m above every spawn, reached by a teleport that capture logic (relays, counters) switches on, which is not run" % (rise * 0.01905)
	if _in_any(live_killing(doc), at):
		return "is inside a hurt volume of %.0f+ damage" % KILLING_DAMAGE
	return ""


## The `trigger_teleport`s the converter left off because map logic switches them on, as travel routes: one aimed at a
## spawn (a manifest from before the converter split those into `not_run.spawn_staging`) is staging, not a route.
static func switched_off_teleports(doc: Dictionary) -> int:
	var n := 0
	for entry: Variant in (doc.get("not_run", {}) as Dictionary).get("switched_off", []):
		var e: Dictionary = entry
		if str(e.get("class", "")) == "trigger_teleport" and not str(e.get("target", "")).begins_with("spawn"):
			n += 1
	return n


## The teleports the converter found aimed at spawns (`not_run.spawn_staging`): respawn pads, ignored as routes.
static func spawn_staging(doc: Dictionary) -> int:
	return ((doc.get("not_run", {}) as Dictionary).get("spawn_staging", []) as Array).size()


## The team-filtered hurt volumes (`mechanics.hurt_team`): each hurts one side only, so none blocks an objective for both.
static func team_hurts(doc: Dictionary) -> Array:
	return (doc.get("mechanics", {}) as Dictionary).get("hurt_team", [])


## The height (manifest units) of the highest spawn, team or free-for-all.
static func top_spawn_height(doc: Dictionary) -> float:
	var top := -INF
	for key: String in ["spawns", "ffa_spawns"]:
		for spawn: Variant in doc.get(key, []):
			top = maxf(top, _vec((spawn as Dictionary).get("origin", [0, 0, 0])).y)
	return top if top > -INF else 0.0


## The manifest's hurt volumes (`mechanics.hurt`).
static func hurts(doc: Dictionary) -> Array:
	return (doc.get("mechanics", {}) as Dictionary).get("hurt", [])


## A volume's `min`/`max` as a box; the converter writes some axes max-first.
static func box_of(volume: Dictionary) -> AABB:
	var a := _vec(volume.get("min", [0, 0, 0]))
	var b := _vec(volume.get("max", [0, 0, 0]))
	var lo := Vector3(minf(a.x, b.x), minf(a.y, b.y), minf(a.z, b.z))
	var hi := Vector3(maxf(a.x, b.x), maxf(a.y, b.y), maxf(a.z, b.z))
	return AABB(lo, hi - lo).grow(16.0)


## Every spawn, team and free-for-all, in manifest units.
static func spawn_points(doc: Dictionary) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for key: String in ["spawns", "ffa_spawns"]:
		for spawn: Variant in doc.get(key, []):
			out.append(_vec((spawn as Dictionary).get("origin", [0, 0, 0])))
	return out


## The killing hurt volumes the game keeps: one holding a spawn is a team spawn room whose filter the converter
## lost, and the game drops it at load (`FcMapMechanics.drop_hurts_holding`), so only the rest kill.
static func live_killing(doc: Dictionary) -> Array[AABB]:
	var spawns := spawn_points(doc)
	var out: Array[AABB] = []
	for hurt: Variant in hurts(doc):
		if float((hurt as Dictionary).get("damage", 0.0)) < KILLING_DAMAGE:
			continue
		var box := box_of(hurt as Dictionary)
		var holds := false
		for at in spawns:
			if box.has_point(at):
				holds = true
				break
		if not holds:
			out.append(box)
	return out


## The trigger audit of one map: `{hurts, damaging, spawn_rooms (damaging volumes holding a spawn, dropped at load),
## live_killing, objectives_in_killing, switched_off_teleports, spawn_staging, team_hurts, ladders, water}`.
static func trigger_audit(doc: Dictionary) -> Dictionary:
	var spawns := spawn_points(doc)
	var damaging := 0
	var rooms := 0
	for hurt: Variant in hurts(doc):
		if float((hurt as Dictionary).get("damage", 0.0)) <= 0.0:
			continue
		damaging += 1
		var box := box_of(hurt as Dictionary)
		for at in spawns:
			if box.has_point(at):
				rooms += 1
				break
	var killing := live_killing(doc)
	var objectives_in := 0
	for key: String in ["control_points", "flag_spawns"]:
		for spot: Variant in doc.get(key, []):
			if _in_any(killing, _vec((spot as Dictionary).get("origin", [0, 0, 0]))):
				objectives_in += 1
	var mechanics: Dictionary = doc.get("mechanics", {})
	return {
		"hurts": hurts(doc).size(), "damaging": damaging, "spawn_rooms": rooms, "live_killing": killing.size(),
		"objectives_in_killing": objectives_in, "switched_off_teleports": switched_off_teleports(doc),
		"spawn_staging": spawn_staging(doc), "team_hurts": team_hurts(doc).size(),
		"ladders": (mechanics.get("ladders", []) as Array).size(), "water": (mechanics.get("water", []) as Array).size(),
	}


static func _in_any(boxes: Array[AABB], at: Vector3) -> bool:
	for box in boxes:
		if box.has_point(at):
			return true
	return false


static func _vec(v: Variant) -> Vector3:
	var a: Array = v if v is Array else [0, 0, 0]
	return Vector3(float(a[0]), float(a[1]), float(a[2])) if a.size() >= 3 else Vector3.ZERO

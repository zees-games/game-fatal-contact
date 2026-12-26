## Places default vehicle pads on imported maps and proves every one against the map's solid and drawn floor.
## Args after "--": [--maps DIR] [--worlds DIR] [--out DIR] [--only a,b].
## Prints "PADS" and "MAP" lines per map; --out writes the files, tools/pads_from_log.py does from a saved log.
extends Node

const FcBspMap := preload("../maps/fc_bsp_map.gd")
const SOLID := 0xFFFFFFFF ^ DRAWN
const DRAWN := 1 << 19
const CELL := 1.5
const MAX_CELLS := 250000
## [width, length, height, drive-out]
const SIZE := {
	"motorcycle": [1.0, 2.2, 1.8, 12.0],
	"humvee": [2.6, 5.0, 2.7, 16.0],
	"tank": [3.9, 7.6, 2.9, 20.0],
	"heli": [10.0, 17.0, 4.5, 0.0],
	"jet": [14.0, 18.0, 5.5, 140.0],
	"gunboat": [2.8, 5.8, 1.8, 14.0],
}
const MIN_AREA := 1400.0
const MID_AREA := 2800.0
const BIG_AREA := 8000.0
const FREE_PADS := 4
## [vehicle, min_players, tier: 1 small, 2 mid, 3 big, 4 huge]. A row is one pad a side.
const TEAM_PLAN := [
	["motorcycle", 0, 1], ["motorcycle", 10, 1],
	["humvee", 0, 2], ["motorcycle", 6, 2], ["humvee", 14, 2],
	["random", 10, 3], ["tank", 14, 3], ["heli", 16, 3], ["random", 24, 3], ["jet", 24, 3],
	["humvee", 8, 4], ["motorcycle", 20, 4], ["tank", 28, 4],
	["gunboat", 0, 1], ["gunboat", 16, 1],
]
const NEUTRAL_PLAN := [
	["random", 14, 1], ["random", 12, 2], ["random", 18, 2], ["random", 20, 3], ["random", 28, 3], ["random", 32, 4],
]

var _space: PhysicsDirectSpaceState3D
var _cells := {}          # Vector2i -> Array[float] floor heights a vehicle can reach
var _water: Array[AABB] = []
var _hurt: Array[AABB] = []
var _spawns: Array[Transform3D] = []
var _tags := PackedStringArray()
var _keep_off: Array[Vector3] = []
var _taken: Array = []    # [Vector3, radius]
var _box := BoxShape3D.new()


func _ready() -> void:
	var args := {}
	var raw := OS.get_cmdline_user_args()
	for i in range(0, raw.size() - 1, 2):
		args[raw[i].trim_prefix("--")] = raw[i + 1]
	var maps := str(args.get("maps", "res://maps/imported_dm"))
	var ids: Array = Array(str(args.get("only", "")).split(",", false))
	if ids.is_empty():
		ids = Array(DirAccess.get_directories_at(maps))
	ids.sort()
	for id: String in ids:
		var t := Time.get_ticks_msec()
		var result := await _map(id, maps.path_join(id), str(args.get("worlds", "res://worlds_dm")).path_join(id))
		if args.has("out"):
			_write(str(args["out"]).path_join(id), id, result.get("pads", []))
		print("PADS ", JSON.stringify({"id": id, "pads": result.get("pads", [])}, "", false))
		result["id"] = id
		result["ms"] = Time.get_ticks_msec() - t
		result["count"] = (result.get("pads", []) as Array).size()
		var kinds := {}
		for pad: Dictionary in result.get("pads", []):
			kinds[pad["vehicle"]] = int(kinds.get(pad["vehicle"], 0)) + 1
		result["kinds"] = kinds
		result.erase("pads")
		print("MAP ", JSON.stringify(result))
	get_tree().quit()


func _write(dir: String, id: String, pads: Array) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	var path := dir.path_join("%s.pads.json" % id)
	if pads.is_empty():
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	var lines := PackedStringArray()
	for pad: Dictionary in pads:
		lines.append("\t\t" + JSON.stringify(pad, "", false))
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("{\n\t\"format\": \"gs-vehicle-pads\",\n\t\"version\": 1,\n\t\"vehicle_pads\": [\n%s\n\t]\n}\n" % ",\n".join(lines))


func _map(id: String, dir: String, world_dir: String) -> Dictionary:
	var manifest := FcBspMap.read_manifest(dir.path_join("%s.json" % id))
	if manifest.is_empty():
		return {"reason": "no manifest"}
	manifest["id"] = id
	var root := Node3D.new()
	add_child(root)
	root.add_child(FcBspMap.build_collision(manifest, dir))
	var drawn := _drawn(root, world_dir.path_join(id))
	await get_tree().physics_frame
	await get_tree().physics_frame
	_space = root.get_world_3d().direct_space_state
	var result := _place(manifest, world_dir.path_join("%s.json" % id)) if drawn else {"reason": "no drawn world"}
	root.queue_free()
	await get_tree().physics_frame
	return result


## The drawn world as a second collision layer: a pad on a floor nobody sees is not placed.
func _drawn(root: Node3D, prefix: String) -> bool:
	var loaded := GSMapBspMesh.load_prefix(prefix)
	if not loaded.ok:
		printerr("place_pads: %s: %s" % [prefix, loaded.error])
		return false
	var mesh: GSMapBspMesh = loaded.value
	var body := StaticBody3D.new()
	body.collision_layer = DRAWN
	body.position = mesh.model_origin(GSMapBspMesh.WORLD)
	var plain := StandardMaterial3D.new()
	for item: Dictionary in mesh.build_meshes(GSMapBspMesh.WORLD, func(_rec: Dictionary) -> Material: return plain):
		if item.get("sky3d", false) or item.get("mesh") == null:
			continue
		var tri: ConcavePolygonShape3D = (item["mesh"] as Mesh).create_trimesh_shape()
		if tri == null:
			continue
		tri.backface_collision = true
		var shape := CollisionShape3D.new()
		shape.shape = tri
		body.add_child(shape)
	root.add_child(body)
	var props := mesh.build_prop_collision()
	if props != null:
		root.add_child(props)
	return body.get_child_count() > 0


func _boxes(list: Variant) -> Array[AABB]:
	var out: Array[AABB] = []
	for v: Variant in list if list is Array else []:
		var a := FcBspMap.to_metres((v as Dictionary).get("min", []))
		out.append(AABB(a, FcBspMap.to_metres((v as Dictionary).get("max", [])) - a).abs())
	return out


func _place(manifest: Dictionary, world_json: String) -> Dictionary:
	var id_dbg := str(manifest["id"])
	var mech: Dictionary = manifest.get("mechanics", {})
	_water = _boxes(mech.get("water"))
	_hurt = _boxes(mech.get("hurt"))
	_hurt.append_array(_boxes(mech.get("hurt_team")))
	for pit: Dictionary in FcBspMap.pits_of(manifest):
		_hurt.append(pit["box"])
	_spawns = FcBspMap.spawns_of(manifest)
	_tags = FcBspMap.spawn_tags_of(manifest)
	_keep_off = []
	_taken = []
	for p: Vector3 in FcBspMap.flag_homes_of(manifest).values():
		_keep_off.append(p)
	var world: Variant = JSON.parse_string(FileAccess.get_file_as_string(world_json))
	for cp: Variant in (world as Dictionary).get("control_points", []) if world is Dictionary else []:
		var at: Array = (cp as Dictionary).get("position", [])
		if at.size() == 3:
			_keep_off.append(Vector3(at[0], at[1], at[2]))
	_flood()
	var area := 0.0
	var outdoor: Array[Vector3] = []
	for key: Vector2i in _cells:
		for y: float in _cells[key]:
			var at := Vector3(key.x * CELL, y, key.y * CELL)
			if _open_sky(at, 9.0):
				area += CELL * CELL
				if key.x % 2 == 0 and key.y % 2 == 0:
					outdoor.append(at)
	var cells := 0
	for key: Vector2i in _cells:
		cells += (_cells[key] as Array).size()
	var info := {"area": int(area), "cells": cells, "spawns": _spawns.size()}
	var hist := {}
	for key: Vector2i in _cells:
		for y: float in _cells[key]:
			var at := Vector3(key.x * CELL, y, key.y * CELL)
			var hit := _ray(at + Vector3.UP * 0.6, at + Vector3.UP * 60.0, SOLID)
			var k := "none"
			if not hit.is_empty():
				var body := hit["collider"] as CollisionObject3D
				var shape := body.shape_owner_get_owner(body.shape_find_owner(hit["shape"])) as Node
				k = "%s/%s/%d" % [body.name, shape.get_meta(&"hull_kind", ""), int(((hit["position"] as Vector3).y - y) / 3.0) * 3]
			hist[k] = int(hist.get(k, 0)) + 1
	var top: Array = hist.keys()
	top.sort_custom(func(a: String, b: String) -> bool: return hist[a] > hist[b])
	print("HIST ", id_dbg, " ", top.slice(0, 8).map(func(k: String) -> String: return "%s=%d" % [k, hist[k]]))
	var pads: Array = []
	var boats := _boat_spots()
	if area < MIN_AREA and boats.size() < 12:
		info["reason"] = "roofed or tight: %d m2 of connected open-air ground" % int(area)
		return info
	var tiers := 0 if area < MIN_AREA else (1 if area < MID_AREA else (2 if area < BIG_AREA else 3))
	var sides := _bases()
	if sides.size() == 2:
		var mirror := _mirror(sides)
		for want: Array in _plan(TEAM_PLAN, tiers, area, boats.size()):
			_pair(pads, want, boats if want[0] == "gunboat" else outdoor, sides, mirror)
		for want: Array in _plan(NEUTRAL_PLAN, tiers, area, boats.size()):
			_add(pads, _find(want[0], _middle(outdoor, sides), sides[0].lerp(sides[1], 0.5)), want, "")
	else:
		var centre := Vector3.ZERO
		for t: Transform3D in _spawns:
			centre += t.origin / _spawns.size()
		var list := _plan(TEAM_PLAN, tiers, area, boats.size()) + _plan(NEUTRAL_PLAN, tiers, area, boats.size())
		list.append_array(_plan(TEAM_PLAN, tiers, area, boats.size()))
		for want: Array in list:
			var from := boats if want[0] == "gunboat" else outdoor
			_add(pads, _find(want[0], _spread(from), centre), want, "")
	if pads.is_empty():
		info["reason"] = "no spot passed the probe (%d m2 of open-air ground)" % int(area)
	_pace(pads)
	info["pads"] = pads
	info["teams"] = sides.size()
	return info


## The rows of a plan this map's size unlocks: [vehicle, min_players], largest vehicles first so they get room.
func _plan(rows: Array, tier: int, area: float, boat_spots: int) -> Array:
	var out: Array = []
	for row: Array in rows:
		var ok: bool = tier >= int(row[2])
		if row[0] == "gunboat":
			ok = boat_spots >= 12
		if int(row[2]) == 4:
			ok = area >= 20000.0
		if ok:
			out.append(row)
	out.sort_custom(func(a: Array, b: Array) -> bool:
		var la: float = SIZE.get(a[0], [0.0, 0.0])[1]
		var lb: float = SIZE.get(b[0], [0.0, 0.0])[1]
		return la > lb if la != lb else int(a[1]) < int(b[1]))
	return out


## [red, blue] spawn centroids, or nothing on a map without two sides.
func _bases() -> Array[Vector3]:
	var sum := {"red": Vector3.ZERO, "blue": Vector3.ZERO}
	var n := {"red": 0, "blue": 0}
	for i in _spawns.size():
		var tag := _tags[i] if i < _tags.size() else ""
		if sum.has(tag):
			sum[tag] += _spawns[i].origin
			n[tag] += 1
	if n["red"] == 0 or n["blue"] == 0:
		return []
	var out: Array[Vector3] = [sum["red"] / n["red"], sum["blue"] / n["blue"]]
	return out if _flat(out[0], out[1]) > 12.0 else ([] as Array[Vector3])


## Whichever of point or line reflection lays the red spawns closest onto the blue ones.
func _mirror(sides: Array[Vector3]) -> Callable:
	var mid := sides[0].lerp(sides[1], 0.5)
	var axis := (sides[1] - sides[0]) * Vector3(1, 0, 1)
	axis = axis.normalized()
	var turn := func(p: Vector3) -> Vector3: return Vector3(2.0 * mid.x - p.x, p.y, 2.0 * mid.z - p.z)
	var flip := func(p: Vector3) -> Vector3: return p - axis * (2.0 * (p - mid).dot(axis))
	var cost := [0.0, 0.0]
	for i in _spawns.size():
		if _tags[i] != "red":
			continue
		for k in 2:
			var at: Vector3 = (turn if k == 0 else flip).call(_spawns[i].origin)
			var best := 1e9
			for j in _spawns.size():
				if _tags[j] == "blue":
					best = minf(best, at.distance_to(_spawns[j].origin))
			cost[k] += best
	return turn if cost[0] <= cost[1] else flip


## One pad a side, the second as near the first's mirror image as fits; neither when either side has no room.
func _pair(pads: Array, want: Array, from: Array[Vector3], sides: Array[Vector3], mirror: Callable) -> void:
	var like: float = {"motorcycle": 10.0, "humvee": 16.0, "tank": 28.0, "heli": 30.0, "jet": 35.0, "random": 22.0}.get(want[0], 18.0)
	like += float(int(want[1]))
	var own: Array = []
	for at: Vector3 in from:
		var d := _flat(at, sides[0])
		if d < _flat(at, sides[1]):
			own.append([absf(d - like) + absf(at.y - sides[0].y) * 2.0, at])
	var red := _find(want[0], _sorted(own), sides[1])
	if red.is_empty():
		return
	var image: Vector3 = mirror.call(red["at"])
	var other: Array = []
	for at: Vector3 in from:
		if _flat(at, sides[1]) < _flat(at, sides[0]):
			other.append([at.distance_to(image), at])
	_taken.append([red["at"], red["radius"]])
	var blue := _find(want[0], _sorted(other), sides[0])
	_taken.pop_back()
	if blue.is_empty():
		return
	_add(pads, red, want, "1")
	_add(pads, blue, want, "2")


func _add(pads: Array, found: Dictionary, want: Array, team: String) -> void:
	if found.is_empty():
		return
	var n := 1
	for pad: Dictionary in pads:
		if pad["vehicle"] == want[0]:
			n += 1
	var at: Vector3 = found["at"]
	_taken.append([at, found["radius"]])
	pads.append({"id": "%s-%d" % [want[0], n], "vehicle": want[0],
		"pos": [snappedf(at.x, 0.01), snappedf(at.y, 0.01), snappedf(at.z, 0.01)], "yaw": found["yaw"], "team": team,
		"respawn_sec": 30, "abandon_sec": 60, "enabled": true, "min_players": want[1], "max_players": 0, "category": ""})


## Raises min_players so that n players open about FREE_PADS + n / 2 pads: a big map fills up with its server and not
## at 16 players. Pads open from the start stay so, and a red and blue pair opens together.
static func _pace(pads: Array) -> void:
	var units: Array = []
	var i := 0
	while i < pads.size():
		var unit: Array = [pads[i]]
		if i + 1 < pads.size() and pads[i]["team"] == "1" and pads[i + 1]["team"] == "2" \
				and pads[i]["vehicle"] == pads[i + 1]["vehicle"]:
			unit.append(pads[i + 1])
		units.append([int(pads[i]["min_players"]), i, unit])
		i += unit.size()
	units.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] if a[0] != b[0] else a[1] < b[1])
	var open := 0
	for row: Array in units:
		open += (row[2] as Array).size()
		if row[0] > 0:
			for pad: Dictionary in row[2]:
				pad["min_players"] = maxi(row[0], 2 * (open - FREE_PADS))


func _sorted(scored: Array) -> Array[Vector3]:
	scored.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] < b[0] if a[0] != b[0] else str(a[1]) < str(b[1]))
	var out: Array[Vector3] = []
	for row: Array in scored:
		out.append(row[1])
	return out


## Ground between the two sides, level with neither's advantage, spread away from pads already placed.
func _middle(from: Array[Vector3], sides: Array[Vector3]) -> Array[Vector3]:
	var rows: Array = []
	for at: Vector3 in from:
		var lean := absf(_flat(at, sides[0]) - _flat(at, sides[1]))
		rows.append([lean - minf(_nearest_taken(at), 25.0), at])
	return _sorted(rows)


func _spread(from: Array[Vector3]) -> Array[Vector3]:
	var rows: Array = []
	for at: Vector3 in from:
		var near := _nearest_taken(at)
		for t: Transform3D in _spawns:
			near = minf(near, _flat(at, t.origin) + 8.0)
		rows.append([-minf(near, 45.0), at])
	return _sorted(rows)


func _nearest_taken(at: Vector3) -> float:
	var best := 1000.0
	for t: Array in _taken:
		best = minf(best, _flat(at, t[0]))
	return best


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## The first candidate, best first, where this vehicle (random: the humvee's room) fits and can leave.
func _find(vehicle: String, candidates: Array[Vector3], toward: Vector3) -> Dictionary:
	var tries := 0
	var boat := vehicle == "gunboat"
	var kind := "humvee" if vehicle == "random" else vehicle
	var size: Array = SIZE[kind]
	var radius := Vector2(size[0], size[1]).length() * 0.5
	for at: Vector3 in candidates:
		if not _apart(at, radius):
			continue
		tries += 1
		if tries > 400:
			break
		var aim := atan2(-(toward.x - at.x), -(toward.z - at.z))
		var first := snappedf(aim, PI / 4.0)
		for step: int in [0, 1, -1, 2, -2, 3, -3, 4]:
			var yaw := first + step * PI / 4.0
			var spot := _fit_boat(at, yaw) if boat else _fit(kind, at, yaw)
			if spot.is_finite():
				return {"at": spot, "yaw": posmod(roundi(rad_to_deg(yaw)), 360), "radius": radius}
	return {}


func _apart(at: Vector3, radius: float) -> bool:
	for t: Transform3D in _spawns:
		if absf(t.origin.y - at.y) < 4.0 and _flat(at, t.origin) < radius + 2.5:
			return false
	for p: Vector3 in _keep_off:
		if absf(p.y - at.y) < 6.0 and _flat(at, p) < radius + 4.0:
			return false
	for t: Array in _taken:
		if _flat(at, t[0]) < radius + float(t[1]) + 1.0:
			return false
	return true


## Where the vehicle's ground point goes, or Vector3.INF: whole footprint on solid drawn floor, clear, and a way out.
func _fit(kind: String, at: Vector3, yaw: float) -> Vector3:
	var size: Array = SIZE[kind]
	var w: float = size[0]
	var long: float = size[1]
	var height: float = size[2]
	var basis := Basis(Vector3.UP, yaw)
	var air := kind == "heli" or kind == "jet"
	var across := ceili(w / (2.0 if air else 1.2))
	var along := ceili(long / (2.0 if air else 1.2))
	var top := -1e9
	for i in across + 1:
		for j in along + 1:
			var p := at + basis * Vector3(w * (float(i) / across - 0.5), 0.0, long * (float(j) / along - 0.5))
			var y := _floor(p, 0.5, 0.5)
			if is_nan(y) or y - at.y > 0.25 or y - at.y < -0.3 or not _seen(Vector3(p.x, y, p.z)) or _bad(Vector3(p.x, y, p.z)):
				return Vector3.INF
			if air and not _open_sky(Vector3(p.x, y, p.z), 30.0):
				return Vector3.INF
			top = maxf(top, y)
	var ground := Vector3(at.x, top, at.z)
	if not _open_sky(ground, 9.0) or not _clear(ground, basis, Vector3(w + 0.4, height, long + 0.4), 0.35):
		return Vector3.INF
	var run: float = size[3]
	var y := top
	var d := 0.0
	while d < run:
		var mid := ground + basis * Vector3(0, 0, -(long * 0.5 + d + 0.75))
		var next := NAN
		for side: float in [0.0, -0.45, 0.45]:
			var p := mid + basis * Vector3(side * w, 0, 0)
			var fy := _floor(Vector3(p.x, y, p.z), 0.8, 0.8)
			if is_nan(fy) or absf(fy - y) > (0.25 if kind == "jet" else 0.45) or _bad(Vector3(p.x, fy, p.z)):
				return Vector3.INF
			if side == 0.0:
				next = fy
		y = next
		if not _clear(Vector3(mid.x, y, mid.z), basis, Vector3(w, height, 1.5), 0.6):
			return Vector3.INF
		d += 1.5
	return ground


func _clear(ground: Vector3, basis: Basis, size: Vector3, lift: float) -> bool:
	_box.size = Vector3(size.x, size.y - lift, size.z)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = _box
	q.transform = Transform3D(basis, ground + Vector3.UP * (lift + _box.size.y * 0.5))
	q.collision_mask = SOLID
	return _space.intersect_shape(q, 1).is_empty()


func _ray(from: Vector3, to: Vector3, mask: int) -> Dictionary:
	return _space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, mask))


static func _sky(hit: Dictionary) -> bool:
	var body := hit["collider"] as CollisionObject3D
	var shape := body.shape_owner_get_owner(body.shape_find_owner(hit["shape"])) as Node
	return str(shape.get_meta(&"hull_kind", "")) == "sky"


## Solid, level, non-sky floor height near p, or NAN.
func _floor(p: Vector3, up: float, down: float) -> float:
	var hit := _ray(p + Vector3.UP * up, p + Vector3.DOWN * down, SOLID)
	if hit.is_empty() or (hit["normal"] as Vector3).y < 0.85 or _sky(hit):
		return NAN
	return (hit["position"] as Vector3).y


func _seen(p: Vector3) -> bool:
	return not _ray(p + Vector3.UP * 0.35, p + Vector3.DOWN * 0.35, DRAWN).is_empty()


func _open_sky(p: Vector3, height: float) -> bool:
	var hit := _ray(p + Vector3.UP * 0.6, p + Vector3.UP * height, SOLID)
	return hit.is_empty() or _sky(hit)


## Standing in a hurt volume, a pit, or water deeper than a wheel.
func _bad(p: Vector3) -> bool:
	var probe := p + Vector3.UP * 0.4
	for box: AABB in _water:
		if box.has_point(probe):
			return true
	for box: AABB in _hurt:
		if box.has_point(probe):
			return true
	return false


## Every place on foot-connected ground a narrow vehicle could drive to from a spawn.
func _flood() -> void:
	_cells = {}
	var queue: Array[Vector3] = []
	var seeds: Array[Vector3] = []
	for t: Transform3D in _spawns:
		seeds.append(t.origin)
	# Objectives too: a spawn room's door is solid here and would trap the fill inside.
	seeds.append_array(_keep_off)
	for s: Vector3 in seeds:
		var y := _floor(s, 1.0, 4.0)
		if not is_nan(y):
			queue.append(Vector3(roundf(s.x / CELL) * CELL, y, roundf(s.z / CELL) * CELL))
	var head := 0
	while head < queue.size() and queue.size() < MAX_CELLS:
		var from := queue[head]
		head += 1
		for dir: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
			var p := from + dir * CELL
			var y := _floor(p, 0.9, 1.6)
			if is_nan(y) or y - from.y > 0.7:
				continue
			var at := Vector3(p.x, y, p.z)
			var key := Vector2i(roundi(p.x / CELL), roundi(p.z / CELL))
			var levels: Array = _cells.get(key, [])
			if levels.any(func(h: float) -> bool: return absf(h - y) < 1.5):
				continue
			var eye := Vector3.UP * (maxf(from.y, y) + 1.0)
			if _bad(at) or not _clear(at, Basis.IDENTITY, Vector3(1.0, 1.9, 1.0), 0.6) \
					or not _ray(Vector3(from.x, 0, from.z) + eye, Vector3(p.x, 0, p.z) + eye, SOLID).is_empty():
				continue
			levels.append(y)
			_cells[key] = levels
			queue.append(at)


## Open water deep enough to float a gunboat, on a 3 m grid at the surface.
func _boat_spots() -> Array[Vector3]:
	var out: Array[Vector3] = []
	var seen := {}
	for box: AABB in _water:
		var x := box.position.x + 1.5
		while x < box.end.x:
			var z := box.position.z + 1.5
			while z < box.end.z:
				var at := Vector3(x, box.end.y, z)
				var key := Vector2i(roundi(x / 3.0), roundi(z / 3.0))
				if not seen.has(key) and _floats(at):
					seen[key] = true
					out.append(at)
				z += 3.0
			x += 3.0
	return out


## A metre of water under the point, air above it.
func _floats(at: Vector3) -> bool:
	var wet := func(p: Vector3) -> bool: return _water.any(func(b: AABB) -> bool: return b.has_point(p))
	return wet.call(at + Vector3.DOWN * 0.9) and not wet.call(at + Vector3.UP * 0.3) \
			and _ray(at + Vector3.UP * 1.5, at + Vector3.DOWN * 1.0, SOLID).is_empty() and _open_sky(at, 9.0)


func _fit_boat(at: Vector3, yaw: float) -> Vector3:
	var size: Array = SIZE["gunboat"]
	var basis := Basis(Vector3.UP, yaw)
	var d: float = size[1] * 0.5
	while d >= -(size[1] * 0.5 + float(size[3])):
		for side: float in [-0.5, 0.0, 0.5]:
			if not _floats(at + basis * Vector3(side * float(size[0]), 0, d)):
				return Vector3.INF
		d -= 1.5
	return at if _clear(at, basis, Vector3(size[0], size[2], size[1]), 0.1) else Vector3.INF

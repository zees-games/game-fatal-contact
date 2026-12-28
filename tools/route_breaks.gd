extends "../examples/bot_map_base.gd"

## Finds where a map's bot routes are cut, by comparing two builds of it (before and after a collision change).
##
## `-- <id>...` prints one `ROUTE {id, spawns, lines}` a map: the walked line, every STEP m, of each route
## between three reference spawns and all the others ([] when the nav does not join the two).
## `-- --against=res://<file>` reads those lines and prints `BREAK {id, routes, lost, breaks}` for the build that is there now:
## how many of the routes are lost and, for each lost one, the stretch of its old line where the mesh is cut.
## gs-map-convert's tools/find_closing_hulls.py names the props standing on those stretches.
const STEP := 0.5
const REACHED := 6.0
## How near a path must end to a point of the line for the two to be joined. REACHED would put the cut that much too far on.
const JOINED := 1.0


func _run() -> void:
	var against := ""
	var ids := PackedStringArray()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--against="):
			against = arg.trim_prefix("--against=")
		else:
			ids.append(arg)
	if against == "":
		for id in ids:
			await _lines(StringName(id))
	else:
		for row: String in FileAccess.get_file_as_string(against).split("\n", false):
			if row.begins_with("ROUTE {"):
				await _breaks(JSON.parse_string(row.trim_prefix("ROUTE ")))
	print("ROUTESUM done")
	get_tree().quit(0)


func _lines(id: StringName) -> void:
	var game := await _open(id)
	if game == null:
		return
	var at: Array[Vector3] = []
	for t: Transform3D in FcMap.by_id(id).spawns:
		at.append(t.origin)
	var refs: Dictionary[int, bool] = {}
	if not at.is_empty():
		for r: int in [0, at.size() / 2, at.size() - 1]:
			refs[r] = true
	var lines := []
	for r in refs:
		for k in at.size():
			if k == r or (refs.has(k) and k < r):
				continue
			var path := _world.route(at[r], at[k])
			var line := []
			if not path.is_empty() and path[path.size() - 1].distance_to(at[k]) <= REACHED:
				path.insert(0, at[r])
				path.append(at[k])
				for p in _walked(path):
					line.append([snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)])
			lines.append(line)
	print("ROUTE ", JSON.stringify({"id": id, "spawns": at.size(), "lines": lines}))
	await _release(game)


func _breaks(before: Dictionary) -> void:
	var id := StringName(str(before.id))
	var game := await _open(id)
	if game == null:
		return
	var routes := 0
	var lost := 0
	var cut := []
	for line: Array in before.lines:
		if line.is_empty():
			continue
		routes += 1
		var points: Array[Vector3] = []
		for p: Array in line:
			points.append(Vector3(p[0], p[1], p[2]))
		var last := points.size() - 1
		if _joins(points[0], points[last], REACHED):
			continue
		var cuts := cut.size()
		var from := 0
		while from < last:
			# The furthest point of the line still joined to `from`, then the next one joined to the goal or to its own successor.
			var near := from
			for i in range(from + 1, last + 1):
				if _joins(points[from], points[i]):
					near = i
			if near == last:
				break
			# A long route stops short with nothing in its way (the path query has a length limit): go on from there.
			if near > from and _joins(points[near], points[near + 1]):
				from = near
				continue
			var far := near + 1
			while far < last and not _joins(points[far], points[last]):
				far += 1
			cut.append(line.slice(near, far + 1))
			from = far
		lost += int(cut.size() > cuts)
	print("BREAK ", JSON.stringify({"id": id, "routes": routes, "lost": lost, "breaks": cut}))
	await _release(game)


func _joins(a: Vector3, b: Vector3, within := JOINED) -> bool:
	var path := _world.route(a, b)
	return not path.is_empty() and path[path.size() - 1].distance_to(b) <= within


func _walked(path: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array([path[0]])
	for i in range(1, path.size()):
		var n := maxi(1, ceili(path[i - 1].distance_to(path[i]) / STEP))
		for k in range(1, n + 1):
			out.append(path[i - 1].lerp(path[i], float(k) / n))
	return out


func _open(id: StringName) -> FcGame:
	var game: FcGame = null
	if FcMap.by_id(id) != null:
		game = await _boot_map(id, 2)
	if game == null:
		print("ROUTE ", JSON.stringify({"id": id, "error": "does not load"}))
	return game

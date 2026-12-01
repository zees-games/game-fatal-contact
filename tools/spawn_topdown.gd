extends SceneTree

## Top-down frames of a map's placed spawns, so a person (or a fresh judge) can see where they stand: the map's own spawns green, the
## converter's baked free-for-all sites magenta, each with a tick for the way it looks. One frame per floor level (spawns grouped by
## height): the camera sits above the highest spawn of the level and clips everything higher than a head above it, so a roof or an upper
## storey does not hide the rooms under it. A site inside a wall or under a floor shows half-buried or not at all.
##
##   xvfb-run -a godot --path . --resolution 1400x1400 --script tools/spawn_topdown.gd -- --local-packs DIR [--maps a,b] [--out DIR]
##
## Prints one `SPAWNTOP` line per frame with the counts and the closest pair of sites. Run it on a GPU box through tools/spawn_topdown.sh.

const FcMap := preload("../maps/fc_map.gd")
const FcMapLighting := preload("../maps/fc_map_lighting.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

const LEVEL_GAP := 3.0  ## Metres between spawn heights that start a new level.
const HEAD := 2.2  ## Metres above a level's highest spawn that stay in the frame.
const MARGIN := 10.0
const OWN := Color(0.1, 1.0, 0.2)
const BAKED := Color(1.0, 0.1, 0.9)

var _out := "screenshots/spawn_topdown"
var _packs := ""
var _maps := PackedStringArray()


func _initialize() -> void:
	var a: PackedStringArray = []
	for arg in OS.get_cmdline_user_args():
		a.append_array(arg.split("=", true, 1) if arg.begins_with("--") else PackedStringArray([arg]))
	var i := 0
	while i + 1 < a.size():
		match a[i]:
			"--out":
				_out = a[i + 1]
			"--local-packs":
				_packs = a[i + 1]
			"--maps", "--map":
				_maps = a[i + 1].split(",", false)
		i += 2
	_run.call_deferred()


func _run() -> void:
	var _keep := FcPresentation.use_scratch_settings("spawn_topdown")
	DirAccess.make_dir_recursive_absolute(_out)
	for id in DirAccess.get_directories_at(_packs):
		var res: GSResult = FcImportedMaps.add_mounted(StringName(id), _packs.path_join(id))
		if not res.ok:
			printerr("spawn_topdown: mounting %s failed: %s" % [id, str(res.error)])
	if _maps.is_empty():
		_maps = DirAccess.get_directories_at(_packs)
	for id in _maps:
		await _map(id)
	quit()


func _map(id: String) -> void:
	var map: FcMap = FcMap.by_id(StringName(id))
	if map == null:
		printerr("spawn_topdown: no map %s" % id)
		return
	var holder := Node3D.new()
	root.add_child(holder)
	holder.add_child(map.to_scene())
	holder.add_child(FcMapLighting.build(map))
	var sites: Array[Dictionary] = []
	for t in map.spawns:
		sites.append({"t": t, "own": true})
	for t in map.ffa_spawns:
		sites.append({"t": t, "own": false})
	var heights: Array[float] = []
	for s in sites:
		heights.append((s["t"] as Transform3D).origin.y)
	heights.sort()
	var levels: Array[Vector2] = []
	var lo := 0.0
	for k in heights.size():
		if k == 0:
			lo = heights[0]
		elif heights[k] - heights[k - 1] > LEVEL_GAP:
			levels.append(Vector2(lo, heights[k - 1]))
			lo = heights[k]
	if not heights.is_empty():
		levels.append(Vector2(lo, heights[heights.size() - 1]))
	for n in levels.size():
		await _frame(id, n, levels[n], sites, holder)
	holder.queue_free()
	await process_frame


func _frame(id: String, n: int, level: Vector2, sites: Array[Dictionary], holder: Node3D) -> void:
	var markers := Node3D.new()
	holder.add_child(markers)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var own := 0
	var baked := 0
	var near := INF
	var here: Array[Vector3] = []
	for s in sites:
		var t: Transform3D = s["t"]
		if t.origin.y < level.x - LEVEL_GAP or t.origin.y > level.y + 0.01:
			continue
		var is_own: bool = s["own"]
		own += int(is_own)
		baked += int(not is_own)
		var p := t.origin
		var xz := Vector2(p.x, p.z)
		lo = lo.min(xz)
		hi = hi.max(xz)
		for q in here:
			near = minf(near, Vector2(q.x, q.z).distance_to(xz) if absf(q.y - p.y) < 2.5 else INF)
		here.append(p)
		markers.add_child(_marker(t, OWN if is_own else BAKED))
	if here.is_empty():
		markers.queue_free()
		return
	var cut := level.y + HEAD
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	var span := maxf(hi.x - lo.x, hi.y - lo.y) + 2.0 * MARGIN
	cam.size = span
	cam.near = 1.0
	cam.far = 600.0
	root.add_child(cam)
	var mid := (lo + hi) * 0.5
	cam.global_position = Vector3(mid.x, cut + cam.near, mid.y)
	cam.rotation_degrees = Vector3(-90, 0, 0)
	cam.current = true
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var path := "%s/%s_L%d.png" % [_out, id, n]
	var _saved := root.get_viewport().get_texture().get_image().save_png(path)
	print("SPAWNTOP %s level %d y %.1f..%.1f own %d baked %d closest pair %.2f m -> %s" % [id, n, level.x, level.y, own, baked, near, path])
	cam.queue_free()
	markers.queue_free()


func _marker(t: Transform3D, colour: Color) -> Node3D:
	var m := Node3D.new()
	m.position = t.origin + Vector3(0, 0.15, 0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = colour
	var disc := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = 0.45
	c.bottom_radius = 0.45
	c.height = 0.06
	disc.mesh = c
	disc.material_override = mat
	m.add_child(disc)
	var tick := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = Vector3(0.14, 0.06, 1.0)
	tick.mesh = b
	tick.material_override = mat
	var yaw := t.basis.get_euler().y
	tick.position = Vector3(-sin(yaw), 0, -cos(yaw)) * 0.7
	tick.rotation.y = yaw
	m.add_child(tick)
	return m

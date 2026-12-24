extends Node

## No player-visible face of a built-in map's bake (lightmaps/<id>.res) is darker than the shade
## floor of maps/fc_light_floor.gd. Faces inside boxes or under the floor are skipped.
## Run: [code]godot --headless --path . res://examples/headless_lightmaps.tscn[/code]

const FcMap := preload("../maps/fc_map.gd")
const FcLightFloor := preload("../maps/fc_light_floor.gd")

## Barycentric samples along a triangle's edge.
const GRID := 12

var _checks := 0
var _failed := 0


func _ready() -> void:
	get_tree().create_timer(120.0).timeout.connect(get_tree().quit.bind(1))

	for id: StringName in FcMap.ids():
		var map: FcMap = FcMap.by_id(id)

		if map != null and not map.is_imported() and ResourceLoader.exists(FcMap.BAKE_PATH % String(id)):
			_test_map(map)

	_check(_checks >= 3, "the three built-in bakes were read")
	print("%d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 or _checks == 0 else 0)


func _check(ok: bool, what: String) -> void:
	_checks += 1

	if not ok:
		_failed += 1
		printerr("FAIL %s" % what)


func _test_map(map: FcMap) -> void:
	var level := map.to_scene()
	var data := ResourceLoader.load(FcMap.BAKE_PATH % String(map.id)) as LightmapGIData
	var bake := FcLightFloor.read(FcMap.BAKE_PATH % String(map.id))
	var layers: Array = bake.get("layers", [])
	var users: Array = data.get("user_data")
	var dark: PackedStringArray = []
	var faces := 0

	for user in data.get_user_count():
		var path := str(data.get_user_path(user)).trim_prefix("../")
		var mesh := level.get_node_or_null(path) as MeshInstance3D

		if mesh == null:
			dark.append("no mesh %s" % path)
			continue

		# user_data is flat: path, uv rect, slice, sub-instance.
		var rect: Rect2 = users[user * 4 + 1]
		var slice: int = users[user * 4 + 2]

		if slice < 0 or slice >= layers.size():
			dark.append("no layer for %s" % path)
			continue

		var samples := _samples(map, mesh, rect, bake["bytes"], layers[slice])

		for normal: Vector3 in samples:
			var values: PackedFloat32Array = samples[normal]
			values.sort()
			faces += 1
			var median := values[values.size() >> 1]

			if median < FcLightFloor.FLOOR * 0.9:
				dark.append("%s %s %.3f" % [path, normal, median])

	level.free()
	_check(faces > 20, "%s: faces were sampled (%d)" % [map.id, faces])
	_check(dark.is_empty(), "%s: %d of %d faces near black: %s" % [
		map.id, dark.size(), faces, ", ".join(dark.slice(0, 6))])


## Luminance per face normal at the points of [param mesh] a player could see.
func _samples(map: FcMap, mesh: MeshInstance3D, rect: Rect2, bytes: PackedByteArray,
		layer: Dictionary) -> Dictionary:
	var arrays := mesh.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var indices: Variant = arrays[Mesh.ARRAY_INDEX]
	var order: PackedInt32Array = indices if indices is PackedInt32Array else PackedInt32Array()

	if order.is_empty():
		order = PackedInt32Array(range(vertices.size()))

	var holder := mesh.get_parent() as Node3D
	var out := {}
	var width: int = layer["width"]
	@warning_ignore("integer_division")
	var height: int = layer["length"] / (width * 4)

	for t in range(0, order.size(), 3):
		var a := order[t]
		var b := order[t + 1]
		var c := order[t + 2]
		var normal := (vertices[c] - vertices[a]).cross(vertices[b] - vertices[a]).normalized().snapped(Vector3.ONE)

		for x in GRID:
			for y in GRID - x:
				var u := (x + 0.33) / GRID
				var v := (y + 0.33) / GRID
				var w := 1.0 - u - v
				var local := vertices[a] * u + vertices[b] * v + vertices[c] * w
				var point: Vector3 = holder.transform * (mesh.transform * local) + normal * 0.1

				if _hidden(map, point):
					continue

				var uv := rect.position + (uvs[a] * u + uvs[b] * v + uvs[c] * w) * rect.size
				var px := clampi(int(uv.x * width), 0, width - 1)
				var py := clampi(int(uv.y * height), 0, height - 1)
				var texel := Color.from_rgbe9995(bytes.decode_u32(int(layer["offset"]) + 4 * (py * width + px)))

				if not out.has(normal):
					out[normal] = PackedFloat32Array()

				out[normal].append(texel.get_luminance())

	return out


## Inside a box, under the floor or outside the arena: nobody sees it, and it may bake black.
func _hidden(map: FcMap, point: Vector3) -> bool:
	if point.y < map.floor_y or absf(point.x) > map.extent or absf(point.z) > map.extent:
		return true

	for box: AABB in map.boxes:
		if box.has_point(point):
			return true

	return false

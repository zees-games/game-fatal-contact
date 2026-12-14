extends GSGameMapRoam

## FC's map roam (docs/map-roam.md) on gs-game's shared GSGameMapRoam: this file only builds one imported map (scene, lighting, brush collision)
## and names its spawns and nav source. tools/map_roam.sh drives it.

const Bsp := preload("res://maps/fc_bsp_map.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMapLighting := preload("../maps/fc_map_lighting.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcLocalMaps := preload("../maps/fc_local_maps.gd")


func _scratch() -> Variant:
	return FcPresentation.use_scratch_settings("map_roam")


func _mount_pack(id: String, dir: String) -> GSResult:
	return FcImportedMaps.add_mounted(StringName(id), dir)


func _default_maps() -> PackedStringArray:
	return PackedStringArray(["crackhouse", "dm-overwatch"])


func _load_map(id: String, holder: Node3D) -> Dictionary:
	var map: FcMap = FcMap.by_id(StringName(id))
	if map == null:
		return {}
	var manifest := FcImportedMaps.manifest_path(StringName(id))
	var body := Bsp.build_collision(Bsp.read_manifest(manifest), manifest.get_base_dir())
	return _built(map, body, holder)


## The unconverted `<id>_orig` pack (gs-map-convert `regen --orig-textures`, staged by `--orig-packs`) dropped into user://maps as a local map and drawn
## the way the game draws one: its own textures and models, the same brushes at the same coordinates as the converted map.
func _load_original(id: String, holder: Node3D) -> Dictionary:
	var src := _orig_packs.path_join(id + GSGameMapRoam.ORIG_SUFFIX)
	if _orig_packs == "" or not DirAccess.dir_exists_absolute(src) or not FcLocalMaps.can_drop():
		return {}
	var local_maps: Object = GSMapLocalMaps  # API 24 by name, as FcLocalMaps does
	local_maps.call(&"accept_dropped", PackedStringArray([src]))
	var map: FcMap = FcMap.by_id(StringName(id + GSGameMapRoam.ORIG_SUFFIX + GSMapLocalMaps.ID_SUFFIX))
	if map == null:
		return {}
	return _built(map, map.to_collision(), holder)


func _built(map: FcMap, body: Node3D, holder: Node3D) -> Dictionary:
	var scene := map.to_scene()
	holder.add_child(scene)
	holder.add_child(FcMapLighting.build(map))
	holder.add_child(body)
	map.collision_root = body
	var spawns: Array[Vector3] = []
	for t in map.spawns:
		spawns.append((t as Transform3D).origin)
	return {"scene": scene, "body": body, "spawns": spawns, "nav_source": map.nav_source()}


## FcMap.dev_texture's generated grid (128 px, a 32 px line) rather than a texture a mounted pack's file was read into: both have no resource path.
func _is_stand_in(tex: Texture2D) -> bool:
	if tex.get_width() != 128 or tex.get_height() != 128:
		return false
	var img := tex.get_image()
	if img == null or img.is_compressed():
		return false
	var grid := FcMap.dev_texture(128, 32, Color(0.80, 0.80, 0.80), Color(0.52, 0.52, 0.52)).get_image()  # the grid maps/fc_bsp_map_materials.gd draws
	return img.get_pixel(0, 0).is_equal_approx(grid.get_pixel(0, 0)) and img.get_pixel(5, 5).is_equal_approx(grid.get_pixel(5, 5)) \
		and img.get_pixel(37, 90).is_equal_approx(grid.get_pixel(37, 90))

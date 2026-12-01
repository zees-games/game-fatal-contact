extends GSGameMapRoam

## FC's map roam (docs/map-roam.md) on gs-game's shared GSGameMapRoam: this file only builds one imported map (scene, lighting, brush collision)
## and names its spawns and nav source. tools/map_roam.sh drives it.

const Bsp := preload("res://maps/fc_bsp_map.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMapLighting := preload("../maps/fc_map_lighting.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")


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
	var scene := map.to_scene()
	holder.add_child(scene)
	holder.add_child(FcMapLighting.build(map))
	var body := Bsp.build_collision(Bsp.read_manifest(manifest), manifest.get_base_dir())
	holder.add_child(body)
	map.collision_root = body
	var spawns: Array[Vector3] = []
	for t in map.spawns:
		spawns.append((t as Transform3D).origin)
	return {"scene": scene, "body": body, "spawns": spawns, "nav_source": map.nav_source()}

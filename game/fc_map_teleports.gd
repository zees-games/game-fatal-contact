extends RefCounted
## Which teleports of a converted map the live map logic runs. The arena manifest bakes a map's `trigger_teleport`s into
## [member FcMap.pits], which both ends predict and which send everybody, always. A teleport for one team, one that starts
## switched off or one the map switches by name needs the live volume; so does one the manifest left out.

const FcMap := preload("../maps/fc_map.gd")


## Whether the live map runs the teleports of [param map]: not on a surf map, where every teleport is a predicted pit, nor
## where they are a jail with a gate of its own.
# hot-script: rules asked once, when a map is built
static func live(map: FcMap) -> bool:
	return map.jail == null and map.movement_profile != &"surf"


## Whether [param volume] of a converted world is a teleport the baked pits get wrong.
static func is_picky(volume: GSMapVolume) -> bool:
	return volume.kind == "teleport" and (volume.disabled or volume.filter not in ["", "<null>"] or not volume.targetname.is_empty())


## Whether a world manifest holds a teleport that only the live map gets right.
static func any_picky(manifest: Dictionary) -> bool:
	return (manifest.get("volumes", []) as Array).any(func(rec: Dictionary) -> bool:
		return str(rec.get("kind", "")) == "teleport" and (bool(rec.get("disabled", false)) \
			or str(rec.get("filter", "")) not in ["", "<null>"] or not str(rec.get("targetname", "")).is_empty()))


## Takes the pits that stand for a picky teleport out of [param map], on both ends alike. The count dropped.
static func drop_picky(map: FcMap, volumes: Array) -> int:
	var spots: Array[Vector3] = []
	for node: GSMapVolumeNode in volumes:
		if node.volume != null and is_picky(node.volume):
			spots.append(node.volume.bounds().get_center())
	var before := map.pits.size()
	map.pits = map.pits.filter(func(pit: Dictionary) -> bool:
		return not spots.any(func(at: Vector3) -> bool: return (pit["box"] as AABB).grow(0.1).has_point(at)))
	return before - map.pits.size()

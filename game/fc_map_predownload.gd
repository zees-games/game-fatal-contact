extends RefCounted

## The `predownload_maps` setting (or `predownload_override` on the client view, for a suite): fetch every published
## map's pack, not only the picked one's. Split out of fc_client_view.gd, which it works on, to keep that under the size gate.

const FcMaps := preload("fc_maps.gd")
const CHANNEL := "arena.map_predownload"


static func wanted(view) -> bool:
	if view.predownload_override:
		return true
	return view.presentation != null and view.presentation.settings != null and view.presentation.settings.get_bool(&"predownload_maps")


## Fetches every delivered map's pack that is not here yet, saying the progress and every failure on screen.
static func run(view) -> Dictionary:
	if view._predownloading:
		return {}
	view._predownloading = true
	var cat: GSMapCatalogue = view._catalogue()
	var total := cat.maps.size()
	var said := func(id: StringName, done: int) -> void:
		var _t: String = view._drop_say("Downloading map packs: %s (%d of %d)" % [id, done + 1, total])
	var out: Dictionary = await FcMaps.predownload(cat, GSMapLoader.new(), true, said)
	view._predownloading = false
	var failed: Dictionary = out["failed"]
	if failed.is_empty():
		var _ok: String = view._drop_say("Map packs downloaded: %d." % (out["fetched"] as Array).size())
	else:
		var lines := PackedStringArray()
		for id in failed:
			lines.append("%s: %s" % [id, failed[id]])
		GSLog.warn(CHANNEL, "map packs could not be downloaded", {"failed": failed})
		var _bad: String = view._drop_say("Could not download %d map pack(s):\n%s" % [failed.size(), "\n".join(lines)])
	return out

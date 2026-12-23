extends RefCounted

## Reads the gun attachments' models under the loading cover and draws each once, as others see it and as the first-person
## view does: the first fitting read its file and compiled its shaders inside a match tick (75-190 ms, owner's profile).

const Dress := preload("res://addons/fc_weapons/view/aw_attachment_dress.gd")
## Metres ahead of the camera the row stands, between two parts, and the seconds it is drawn for (as the drop looks').
const AHEAD := 6.0
const APART := 0.2
const DRAWN_SEC := 0.25


static func paths() -> Array[String]:
	var out: Array[String] = []
	for id: Variant in AwAttachmentPack.ROWS:
		out.append(str(AwAttachmentPack.art_of(StringName(str(id))).get("path", "")))
	return out


## Starts the reads on the loader's threads; does nothing headless or without them (the web reads them after the cover).
static func request() -> void:
	if GSPlatform.is_headless():
		return
	for path in paths():
		var _asked := AwModelCache.request(path)


## Ends every read still running, for an exit mid-load.
static func drain() -> void:
	for path in paths():
		var _busy := AwModelCache.reading(path, true)


## One attachment a call, on [param state]'s spare view model and a row ahead of [param camera]; true when all are drawn.
static func step(state: Dictionary, camera: Camera3D) -> bool:
	var spare := state.get("spare") as AwViewModel
	if spare == null or camera == null or not GSLoadBudget.loader_threads_usable():
		return true
	var all := paths()
	var next := int(state.get("attach_next", 0))
	if next >= all.size():
		return true
	if AwModelCache.reading(all[next]):
		return false
	var row := state.get("attach_row") as Node3D
	if row == null:
		row = Node3D.new()
		row.name = "AttachmentWarm"
		camera.add_child(row)
		row.position = Vector3(0.0, 0.0, -AHEAD)
		state["attach_row"] = row
	var entry := AwAttachmentPack.art_of(StringName(str(AwAttachmentPack.ROWS.keys()[next])))
	for view: bool in [false, true]:
		var part := AwModelCache.instantiate_merged(all[next])
		if part == null:
			continue
		row.add_child(part)
		part.position.x = (float(next * 2 + int(view)) - float(all.size()) + 0.5) * APART
		var _lit := Dress.light_reticles(part)
		var _toned := Dress.tone_to_gun(part)
		if entry.has("beam"):
			part.add_child(Dress.Laser.make(entry["beam"]))
		if view:
			spare._set_on_top(part)
	state["attach_next"] = next + 1
	if next + 1 < all.size():
		return false
	camera.get_tree().create_timer(DRAWN_SEC).timeout.connect(row.queue_free)
	return true

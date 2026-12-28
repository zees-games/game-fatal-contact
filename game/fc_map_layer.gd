extends RefCounted
## Fatal Contact's side of gs-game's map layer (gs-game 88, its docs/map-layer.md): the server opens it, imported maps are patched with its world edits, and its player and weapon spawns go into the match.
## Everything here is by path and by name, so a shell without the layer still loads this pack.

const SCRIPT := "res://addons/gs_game/runtime/gs_game_map_layers.gd"
const NET_META := &"gs_map_layers"
## The same word, as the group its layers nodes are in.
const LAYERS_GROUP := &"gs_map_layers"
const DIR := "user://map_layers"
const CHANNEL := &"fc.map_layer"
const WATCH_META := &"fc_watch"
## The entity that carries a map's edited vehicle pads: the editor writes pads to a file on its own machine, the layer is what reaches a server.
const PADS_ID := "fc_vehicle_pads"


## The layers script, or null on a shell older than the layer.
static func script() -> GDScript:
	return load(SCRIPT) as GDScript if ResourceLoader.exists(SCRIPT) else null


## The node on [param net] (before its schema seals), with [param game] following its spawn edits.
static func attach(game: Node, net: GSNetManager) -> void:
	var s := script()
	if s == null:
		return
	var layers: Node = s.call(&"attach", net)
	if layers == null or layers.has_meta(WATCH_META):
		return
	var watch := Watch.new()
	watch.game = game
	watch.layers = layers
	# The node holds the watch: a signal connection alone would not keep it.
	layers.set_meta(WATCH_META, watch)
	var doc: Object = layers.get(&"layer")
	doc.connect(&"changed", watch.on_changed)
	doc.connect(&"replaced", watch.on_replaced)


## The server's: loads [param map_id]'s layer. Nothing on a client, which is sent the server's.
static func open(net: GSNetManager, map_id: String) -> void:
	if net == null or not net.is_server or not net.has_meta(NET_META):
		return
	var res: GSResult = net.get_meta(NET_META).call(&"open", map_id)
	if not res.ok:
		GSLog.warn(CHANNEL, "map layer not opened", {"map": map_id, "why": res.error.message})


## What the open layer holds of [param kind] ("spawns", "weapons") for [param map_id]; empty without one.
static func table(map_id: String, kind: String) -> Dictionary:
	var s := script()
	var layers: Object = s.call(&"current", map_id) if s != null else null
	return layers.get(&"layer").call(&"table", kind) if layers != null else {}


## The vehicle pads [param map_id]'s open layer holds (an Array), or null when it holds none.
static func pads(map_id: String) -> Variant:
	var item: Variant = table(map_id, "entities").get(PADS_ID)
	return (item as Dictionary).get("pads") if item is Dictionary else null


## Puts [param list] in [param map_id]'s open layer, which tells the server and every client. Nothing without one.
static func keep_pads(map_id: String, list: Array) -> void:
	var s := script()
	if s == null:
		return
	var layers: Object = s.call(&"current", map_id)
	if layers == null:
		GSLog.warn(CHANNEL, "vehicle pads not kept in the map layer", {"map": map_id, "why": "no map layer yet"})
		return
	var doc: Object = layers.get(&"layer")
	var res: GSResult = doc.call(&"change", "entities", PADS_ID, {"pads": list}) if doc.call(&"has_item", "entities", PADS_ID) else doc.call(&"add", "entities", {"classname": PADS_ID, "pads": list}, PADS_ID)
	if not res.ok:
		GSLog.warn(CHANNEL, "vehicle pads not kept in the map layer", {"map": map_id, "why": res.error.message})


## [param world] (a converted map's manifest or world doc) with [param map_id]'s world edits over it: a copy when there are any, since manifests are cached.
static func patched(world: Dictionary, map_id: String) -> Dictionary:
	var s := script()
	if s == null or world.is_empty() or (s.call(&"current", map_id) == null and not FileAccess.file_exists(str(s.call(&"file_in", DIR, map_id)))):
		return world
	var copy := world.duplicate(true)
	var res: GSResult = s.call(&"patch_world", copy, map_id)
	if not res.ok:
		GSLog.warn(CHANNEL, "map layer world edits not applied", {"map": map_id, "why": res.error.message})
		return world
	return copy if int((res.value as Dictionary).get("applied", 0)) > 0 else world


## The layers node of [param map_id] on the server's side ([param authority]) or a client's; null without one.
static func _layers_node(map_id: String, authority: bool) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if script() == null or tree == null:
		return null
	for layers: Node in tree.get_nodes_in_group(LAYERS_GROUP):
		if bool(layers.call(&"is_authority")) == authority and str(layers.get(&"layer").get(&"map_id")) == map_id:
			return layers
	return null


## Whether the map editor may have changed [param map_id]'s physics props on this end: its layer is open here, or the server has its file.
static func has_phys(map_id: String, authority: bool) -> bool:
	if _layers_node(map_id, authority) != null:
		return true
	var s := script()
	return s != null and authority and FileAccess.file_exists(str(s.call(&"file_in", DIR, map_id)))


## [param base] (a map document's `phys_props`) with the editor's changes; [param solids] are the map's hulls as boxes.
static func phys_rows(base: Array, map_id: String, solids: Array, authority: bool) -> Array:
	return script().call(&"phys_rows", base, map_id, solids, authority)


## Hands the layer's own placed props the bodies [param field] made of them, once per field. False while the layer is not here yet.
static func carry_phys(field: Node, rows: Array, map_id: String, authority: bool) -> bool:
	if _layers_node(map_id, authority) == null:
		return false
	script().call(&"carry_phys", field, rows, map_id, authority)
	return true


static var _port_spawns: Object = ClassDB.instantiate(&"GSSimFcLate") if ClassDB.class_exists(&"GSSimFcLate") else null

## Puts the layer's player spawns over [param sites].
# native-twin: GSSimFcLate.apply_spawns
static func apply_spawns(sites: Array[GSSpawnSite], map_id: String) -> void:
	_port_spawns.apply_spawns(preload("fc_map_layer.gd"), sites, map_id)


## The map's weapon points: the layer's, then [param profiles]' (F9) entries over them by id.
static func weapon_points(profiles: GSProfileSet, map_id: String) -> Array[Dictionary]:
	var points := table(map_id, "weapons").duplicate(true)
	if points.is_empty():
		return GSWeaponSpawnOverrides.load_points(profiles, map_id)
	if profiles != null and profiles.has_id(map_id):
		var res := profiles.load_profile(map_id)
		var saved: Variant = (res.value as GSProfile).get_value("points", {}) if res.ok else null
		if saved is Dictionary:
			for id: Variant in (saved as Dictionary):
				var over: Variant = saved[id]
				if over is Dictionary and points.get(str(id)) is Dictionary:
					(points[str(id)] as Dictionary).merge(over as Dictionary, true)
				else:
					points[str(id)] = over
	return GSWeaponSpawnOverrides.points_of(points)


## Re-reads a kind of point once a frame when the layer's changes, and only if the layer has or had some: rebuilding spawn sites is not free.
class Watch extends RefCounted:
	var game: Node = null
	var layers: Node = null
	var _had := {"spawns": false, "weapons": false}
	var _due := {}
	var _had_pads := false

	func on_changed(kind: String, id: String, _item: Dictionary) -> void:
		if _had.has(kind):
			_later(kind)
		elif id == PADS_ID:
			_later("pads")

	func on_replaced() -> void:
		var doc: Object = layers.get(&"layer")
		for kind: String in _had:
			if _had[kind] or not (doc.call(&"table", kind) as Dictionary).is_empty():
				_later(kind)
		if _had_pads or (doc.call(&"table", "entities") as Dictionary).has(PADS_ID):
			_later("pads")

	func _later(kind: String) -> void:
		if _due.is_empty():
			_run.call_deferred()
		_due[kind] = true

	func _run() -> void:
		var due := _due.keys()
		_due = {}
		if not is_instance_valid(game) or not is_instance_valid(layers):
			return
		var doc: Object = layers.get(&"layer")
		for kind: String in due:
			if kind == "pads":
				_had_pads = (doc.call(&"table", "entities") as Dictionary).has(PADS_ID)
				var vehicles: Object = game.get(&"vehicles")
				if vehicles != null:
					vehicles.call(&"read_pads")
				continue
			_had[kind] = not (doc.call(&"table", kind) as Dictionary).is_empty()
			var target: Object = game.get(&"player_stack" if kind == "spawns" else &"weapon_spawns")
			if target != null:
				target.call(&"refresh_spawns" if kind == "spawns" else &"refresh")

extends RefCounted
## Wires gs-game's in-game map editor to this game: the camera, the map's shot trace, the points the match shows, and the live apply.
## Shift+F9 (or the `world_edit` console command) opens the world-doc editor on the loaded converted map's `worlds/<id>/<id>.json`.


const FcConfig := preload("fc_config.gd")
const FcGame := preload("fc_game.gd")
const FcContent := preload("fc_content.gd")
const FcModes := preload("fc_modes.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcMapLayer := preload("fc_map_layer.gd")
const FcPaths := preload("fc_paths.gd")


## A server's workbench over [param binder]'s config: no panel (the `;` panel and F9 map editor live on clients).
## The caller adds it to the tree; FcModule adds the map sets and starts it once the fc_ambient* cvars exist.
static func server_workbench(game: FcGame, binder: GSGameConfigBinder) -> GSGameWorkbench:
	var wb := GSGameWorkbench.new()
	wb.name = "Workbench"
	wb.dedicated = DisplayServer.get_name() == "headless"
	add_config_sets(wb, game, binder)
	game.workbench = wb
	return wb


## The game settings and flashlight sets, the same on every side that may edit them.
static func add_config_sets(wb: GSGameWorkbench, game: FcGame, binder: GSGameConfigBinder) -> void:
	for set: GSProfileSet in binder.profile_sets():
		wb.add_set(set, "Game settings: %s" % set.rel_path.trim_prefix("config_"))
	var _fl := game.flashlight_conf()
	for set: GSProfileSet in game.flashlight_binder.profile_sets():
		wb.add_set(set, "Flashlight")


## The client end of the remote workbench on [param net]. With the proof that this client started [param sim_host] (null on
## anybody else's server) from the start: a sim host's link is already playing, so the ask goes out during the netcode build.
static func remote_client(net: GSNetManager, sim_host: Node, game: FcGame) -> GSGameWorkbenchRemoteClient:
	# The map layer, whose edits the remote workbench permits.
	FcMapLayer.attach(game, net)
	var remote := GSGameWorkbenchRemoteClient.attach(net)
	# By name: an older shell's gs-game has no such field, and solo there plays without edit rights.
	if remote != null and sim_host != null and &"proof" in remote:
		remote.set(&"proof", sim_host.get(&"proof"))
	return remote


## A client's remote workbench when its server is [param sim_host], started by this client (null on anybody else's):
## the sets in-process solo edits. Call before [param wb] is in the tree.
static func hosted_solo(wb: GSGameWorkbench, sim_host: Node, game: FcGame) -> void:
	GSNetProfileLink.max_row_bytes = GSNetProfileLink.MAX_ROW if sim_host == null else 0
	if sim_host == null:
		return
	# On a config of its own: this client's rules come from the server, not from the files.
	add_config_sets(wb, game, FcConfig.make_binder(FcConfig.new(), "user://cfg/arena.json"))


## Builds the mode under [param host] for [param wb]; null when the editor addon is absent or the workbench has no api.
static func attach(host: Node, wb: GSGameWorkbench, game: FcGame, camera_fn: Callable) -> GSGameMapEditMode:
	if wb == null or wb.api == null or game == null or not GSGameMapEditMode.available():
		return null
	var mode := GSGameMapEditMode.new()
	mode.name = "MapEdit"
	mode.workbench = wb
	mode.camera_fn = camera_fn
	mode.map_id_fn = func() -> String: return String(game.map.id) if game.map != null else ""
	mode.ray_fn = func(from: Vector3, dir: Vector3) -> Dictionary: return _ray(game, from, dir)  # hot-script: menu editor or admin tool, driven by input. Per-tick work here: WRITE IT IN RUST.
	mode.shown_fn = func() -> Array: return shown(game)
	mode.weapon_shown_fn = func() -> Array: return shown_weapons(game)
	mode.weapon_ids = FcContent.weapon_table().keys()
	mode.typing_fn = func() -> bool: return GSGameWorkbench.text_has_focus(host.get_viewport().gui_get_focus_owner())  # hot-script: menu editor or admin tool, driven by input. Per-tick work here: WRITE IT IN RUST.
	mode.world_fn = func() -> Node: return game
	# gs-game 73 members, set by name so the pinned older shell (no world editor) still loads this pack.
	if &"world_doc_fn" in mode:
		mode.set(&"world_doc_fn", func() -> String: return world_doc(game))
		mode.set(&"world_mode_tags", world_mode_tags())
	host.add_child(mode)
	_add_vehicle_pads(mode, game)
	mode.edited.connect(func(_point: String) -> void:
		if mode.editor != null and game.map != null:
			apply_live(game, str(mode.editor.get("profile_kind")), String(game.map.id)))
	var rt := wb.api.runtime as GSProfileRuntime
	if rt != null:
		rt.profile_changed.connect(func(kind: String, id: String, _rev: int) -> void: apply_live(game, kind, id))
	return mode


## By path: an older shell's gs-game or gs-vehicle has neither.
const VEHICLE_PADS := "res://addons/gs_game/runtime/gs_game_map_edit_vehicle_pads.gd"
const VEHICLE_PROVIDERS := "res://addons/gs_vehicle/core/gs_vehicle_providers.gd"


## The editor's vehicle pads, offering every provider addon's vehicles; without one a pad is refused and says why.
static func _add_vehicle_pads(mode: GSGameMapEditMode, game: FcGame) -> void:
	if not mode.has_method(&"register_provider") or not ResourceLoader.exists(VEHICLE_PADS) or not ResourceLoader.exists(VEHICLE_PROVIDERS):
		return
	var providers: GDScript = load(VEHICLE_PROVIDERS)
	var vehicles := func() -> Array:
		var out: Array = []
		for def: Variant in providers.call(&"catalogue").get("vehicles"):
			out.append({"id": String(def.id), "label": str(def.display_name)})
		return out
	var pads: RefCounted = (load(FcPaths.rebase("res://game/fc_vehicle_pads_edit.gd")) as GDScript).new(func() -> String: return pads_doc(game), vehicles, mode.may_edit)
	pads.set(&"teams_fn", func() -> Array: return vehicle_teams(game))
	pads.set(&"map_id_fn", mode.map_id_fn)
	pads.connect(&"applied", func(list: Array) -> void:
		FcMapLayer.keep_pads(String(mode.map_id_fn.call()), list)
		if game.vehicles != null and game.vehicles.pads != null:
			game.vehicles.pads.call(&"apply", list))
	mode.call(&"register_provider", pads)


## The sides a vehicle pad can be kept for, `{id, label}`: the running mode's own, or none in a free-for-all.
static func vehicle_teams(game: FcGame) -> Array:
	var out: Array = []
	if game == null:
		return out
	for side: GSTeam in game.teams():
		out.append({"id": str(side.id), "label": side.display_name if not side.display_name.is_empty() else "Team %d" % side.id})
	return out


## The converted world json of the loaded map (a delivered pack's own `worlds/` first, then the linked roots), or "" for a built-in map or one without a world.
static func world_doc(game: FcGame) -> String:
	if game == null or game.map == null:
		return ""
	var manifest := str(game.map.manifest_path)
	var prefix := FcBspMap.world_prefix(String(game.map.id), manifest.get_base_dir() if not manifest.is_empty() else "")
	return prefix + ".json" if not prefix.is_empty() else ""


## The document the running map's vehicle pads are saved beside: the world json, else (a built-in map) one in the user folder, which need not exist.
static func pads_doc(game: FcGame) -> String:
	var world := world_doc(game)
	if not world.is_empty():
		return pads_home(world, String(game.map.id), [FcPaths.rebase(FcBspMap.WORLD_ROOT), FcPaths.rebase(FcBspMap.WORLD_ROOT_DM)])
	if game == null or game.map == null:
		return world
	return "user://world_edits/%s/%s.json" % [game.map.id, game.map.id]


## [param world] (the world json the map loads) unless it has no pads file beside it and one of [param roots] holds
## `<id>/<id>.pads.json`: a map that carries its own world (`maps/<id>/worlds`) keeps its default pads in the map repo's root.
static func pads_home(world: String, id: String, roots: Array) -> String:
	if FileAccess.file_exists(world.get_basename() + ".pads.json"):
		return world
	for root: String in roots:
		var kept := root.path_join(id).path_join(id)
		if FileAccess.file_exists(kept + ".pads.json"):
			return kept + ".json"
	return world


## The tags the world editor's 1..9 keys toggle on a spawn: every mode this game plays, by id.
static func world_mode_tags() -> PackedStringArray:
	var out := PackedStringArray()
	for id: StringName in FcModes.ids():
		out.append(String(id))
	return out


## Adds `world_edit` to [param client]'s console: it opens or closes [param mode]'s world-doc editor, like Shift+F9. False without a console or without gs-game 73's world editor.
static func bind_console(mode: GSGameMapEditMode, client: GSGameClient) -> bool:
	if mode == null or not mode.has_method(&"toggle_world") or client == null or client.console == null or not is_instance_valid(client.console) or not ResourceLoader.exists(GSGameClient.LOCAL_SCRIPT):
		return false
	var local: Object = (load(GSGameClient.LOCAL_SCRIPT) as GDScript).new()
	local.call(&"add_command", &"world_edit", "World editor on the loaded map's world json (Shift+F9): world_edit", func(_args: PackedStringArray) -> Variant:
		var res: GSResult = mode.call(&"toggle_world")
		if not res.ok:
			return res
		return "world edit " + ("on" if mode.call(&"is_world_active") else "off"))
	client.console.call(&"add_source", local)
	return true


## The match's spawn sites as editor entries: every id with its position, yaw, team, enabled, weight, tags and kind.
static func shown(game: FcGame) -> Array:
	var out: Array = []
	if game == null or game.player_stack == null or game.player_stack.spawns == null:
		return out
	for site: GSSpawnSite in game.player_stack.spawns.sites():
		var e := GSSpawnOverrides.entry_of(site)
		e["id"] = String(site.id)
		out.append(e)
	return out


## The map's weapon points as editor entries (id, pos, yaw, weapon, respawn_sec, enabled).
static func shown_weapons(game: FcGame) -> Array:
	var out: Array = []
	if game == null or game.map == null or game.player_stack == null:
		return out
	for p: Dictionary in FcMapLayer.weapon_points(game.player_stack.weapon_spawn_overrides, String(game.map.id)):
		var at: Vector3 = p["position"]
		out.append({"id": p["id"], "pos": [at.x, at.y, at.z], "yaw": p["yaw"], "weapon": p["weapon"], "respawn_sec": p["respawn_sec"], "enabled": true})
	return out


# hot-script: rules runs when maps are listed, built, baked or loaded. Per-tick work here: WRITE IT IN RUST.
static func _ray(game: FcGame, from: Vector3, dir: Vector3) -> Dictionary:
	var trace: GSTrace = game.combat.trace if game.combat != null else null
	if trace == null:
		return {}
	var hit := trace.ray(from, dir, 400.0)
	return {"position": hit.point, "normal": hit.normal} if hit.ok() else {}


## Applies the saved points to the running match: a `spawn` profile for the shown map rebuilds the director's sites.
static func apply_live(game: FcGame, kind: String, id: String) -> void:
	if game == null or game.map == null or id != String(game.map.id):
		return
	if kind == GSWeaponSpawnOverrides.KIND:
		if game.weapon_spawns != null:
			game.weapon_spawns.refresh()
		return
	if kind != GSSpawnOverrides.KIND:
		return
	if game.player_stack != null:
		game.player_stack.refresh_spawns()

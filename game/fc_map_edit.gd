class_name FcMapEdit
extends RefCounted
## Wires gs-game's in-game map editor to this game: the camera, the map's shot trace, the points the match shows, and the live apply.


const FcGame := preload("fc_game.gd")


## Builds the mode under [param host] for [param wb]; null when the editor addon is absent or the workbench has no api.
static func attach(host: Node, wb: GSGameWorkbench, game: FcGame, camera_fn: Callable) -> GSGameMapEditMode:
	if wb == null or wb.api == null or game == null or not GSGameMapEditMode.available():
		return null
	var mode := GSGameMapEditMode.new()
	mode.name = "MapEdit"
	mode.workbench = wb
	mode.camera_fn = camera_fn
	mode.map_id_fn = func() -> String: return String(game.map.id) if game.map != null else ""
	mode.ray_fn = func(from: Vector3, dir: Vector3) -> Dictionary: return _ray(game, from, dir)
	mode.shown_fn = func() -> Array: return shown(game)
	mode.typing_fn = func() -> bool: return GSGameWorkbench.text_has_focus(host.get_viewport().gui_get_focus_owner())
	mode.world_fn = func() -> Node: return game
	host.add_child(mode)
	var rt := wb.api.runtime as GSProfileRuntime
	if rt != null:
		rt.profile_changed.connect(func(kind: String, id: String, _rev: int) -> void: apply_live(game, kind, id))
	return mode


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


static func _ray(game: FcGame, from: Vector3, dir: Vector3) -> Dictionary:
	var trace: GSTrace = game.combat.trace if game.combat != null else null
	if trace == null:
		return {}
	var hit := trace.ray(from, dir, 400.0)
	return {"position": hit.point, "normal": hit.normal} if hit.ok() else {}


## Applies the saved points to the running match: a `spawn` profile for the shown map rebuilds the director's sites.
static func apply_live(game: FcGame, kind: String, id: String) -> void:
	if kind != GSSpawnOverrides.KIND or game == null or game.map == null or id != String(game.map.id):
		return
	if game.player_stack != null:
		game.player_stack.refresh_spawns()

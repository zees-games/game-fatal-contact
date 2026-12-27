extends Node

const FcPresentation := preload("../game/fc_presentation.gd")

## Pressing B costs no allocation worth a hitch: the weapon previews render through one shared
## viewport, so the first open after the prewarm makes no viewport or preview, and later opens
## create no viewport, preview or node. `tools/loadout_open_cost.tscn` measures milliseconds.

const OPENS := 4

var _checks := 0
var _failed := 0
var _client: Node = null
var _menu: Object = null
var _gm: GSMenu = null
var _previews: AwWeaponPreview = null
var _ids: Array = []
var _screen: GSMenuLoadoutScreen = null
var _ports_before := 0
var _views_before := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var _scratch := FcPresentation.use_scratch_settings("headless_loadout_open")
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	if not condition or OS.get_environment("VERBOSE") != "":
		print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())


func _viewports(n: Node) -> int:
	var c := 1 if n is SubViewport else 0
	for k in n.get_children():
		c += _viewports(k)
	return c


## The ids the menu offers that have a model to draw.
func _art_ids() -> Array:
	var out: Array = []
	for id: Variant in AwWeaponArtTable.table().keys():
		var art := AwWeaponArtTable.get_art(StringName(id))
		if art != null and art.model_path != "":
			out.append(StringName(id))
	return out


func _run() -> void:
	print("game-fatal-contact: B costs no allocation after the prewarm")
	if not await _until(func() -> bool: return _client.get("player") != null and _client.get("loadout_menu") != null, 30.0):
		_check(false, "the offline client has its player and loadout menu")
		get_tree().quit(1)
		return
	if not await _until(func() -> bool: return bool(_client.call(&"is_ready_to_show")), 60.0):
		_check(false, "the loading cover lifts")
		get_tree().quit(1)
		return
	_menu = _client.get("loadout_menu")
	_gm = _client.get("game_menu")
	_previews = _client.call(&"weapon_previews")
	_ids = _art_ids()
	_check(_ids.size() >= 20, "the arsenal has weapons with art to draw", str(_ids.size()))
	await _phase_warmup()
	await _phase_first_open()
	_phase_slots()
	await _phase_reopens()
	await _phase_wire()
	print("headless_loadout_open: %d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


## B on a server (solo too) gets the offer in a notice, and a notice drops data over its cap whole: nothing opens.
func _phase_wire() -> void:
	var game: Node = _client.get("game")
	var player: Object = _client.get("player")
	var key: String = load("res://game/fc_game.gd").storage_key(int(player.get("player_id")))
	var offer: Dictionary = await game.get("loadout_command").call(&"offer", key, true)
	var plain: Dictionary = game.call(&"plain_data", offer)
	var sent := GSNotice.make(&"", "", -1.0, &"loadout_menu", plain)
	_check(not sent.data.is_empty() and not GSNotice.from_wire(sent.to_wire()).data.is_empty(), "the offer fits the notice B opens on",
		"%d bytes, cap %d" % [var_to_bytes(plain).size(), GSNotice.max_data_bytes])


## What the load cover does: every picture, one viewport, a frame each.
func _phase_warmup() -> void:
	var ports0 := _previews.ports_made()
	_previews.warm()
	_check(_previews.is_warming(), "the warm-up is spread over frames, not done in the call")
	var done := [false]
	var _c := _previews.warmed.connect(func() -> void: done[0] = true)
	_check(await _until(func() -> bool: return done[0], 120.0), "the warm-up finishes")
	await _frames(2)
	_check(not _previews.is_warming(), "and is no longer ticking")
	_check(_previews.cached_count() >= _ids.size(), "every weapon with art has its picture cached", "%d of %d" % [_previews.cached_count(), _ids.size()])
	# Headless has no pixels to read back, so it falls back to a viewport per id; a display uses one for all.
	var ports_for_warm := _previews.ports_made() - ports0
	_check(ports_for_warm <= (_ids.size() if DisplayServer.get_name() == "headless" else 1), "the warm-up made %d viewports" % ports_for_warm)
	print("  warm-up made %d viewports for %d weapons" % [ports_for_warm, _ids.size()])


## The screen drawn hidden on the offer, then the first open costs nothing.
func _phase_first_open() -> void:
	if _menu.has_method(&"prepare"):
		await _menu.call(&"prepare")
	_views_before = _viewports(get_tree().root)
	_ports_before = _previews.ports_made()
	var first_added := [0]
	# A spawned, armed player grows its own held-gun effect nodes by itself; the menu is what is counted.
	var count_first := func(_node: Node) -> void:
		if not _is_world_body(_node):
			first_added[0] += 1
	get_tree().node_added.connect(count_first)
	await _menu.call(&"open")
	await _frames(2)
	get_tree().node_added.disconnect(count_first)
	_screen = _gm.loadout_screen
	_check(_screen != null and _screen.is_open(), "B opens the loadout screen")
	_check(_previews.ports_made() == _ports_before, "the first open renders no weapon", "%d new" % (_previews.ports_made() - _ports_before))
	_check(_viewports(get_tree().root) == _views_before, "the first open makes no viewport", "%d -> %d" % [_views_before, _viewports(get_tree().root)])
	_check(first_added[0] == 0 or not _menu.has_method(&"prepare"), "the first open puts no node into the tree", "%d entered" % first_added[0])
	_screen.close()
	await _frames(3)


## Every slot's pictures too: a click on another tab renders nothing either.
func _phase_slots() -> void:
	var slot_count := _screen.slots().size()
	for s in slot_count:
		_screen.show_slot(s)
	_check(_previews.ports_made() == _ports_before and _viewports(get_tree().root) == _views_before, "paging every slot (%d) renders nothing" % slot_count)
	_screen.show_slot(0)


## Second and later opens: the same nodes, nothing new.
func _phase_reopens() -> void:
	var settled_nodes := -1
	var last_tally := _tally(get_tree().root, 5)
	for n in OPENS:
		var added := [0]
		var who: Array[String] = []
		var count := func(_node: Node) -> void:
			if not _is_world_body(_node):
				added[0] += 1
				who.append(str(_node.get_path()))
		get_tree().node_added.connect(count)
		await _menu.call(&"open")
		await _frames(3)
		get_tree().node_added.disconnect(count)
		var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)) - _body_nodes(get_tree().root)
		var by_path := _tally(get_tree().root, 5)
		var moved := _tally_diff(last_tally, by_path)
		last_tally = by_path
		_check(_previews.ports_made() == _ports_before, "open %d makes no preview viewport" % (n + 2))
		_check(_viewports(get_tree().root) == _views_before, "open %d makes no viewport" % (n + 2))
		if settled_nodes >= 0:
			_check(nodes <= settled_nodes, "open %d does not grow the node count (the idle pool trim may shrink it)" % (n + 2), "%d -> %d %s" % [settled_nodes, nodes, moved])
		settled_nodes = nodes
		_check(added[0] == 0, "open %d puts no node into the tree" % (n + 2), "%d entered %s" % [added[0], who.slice(0, 4)])
		print("  open %d: %d nodes entered the tree, tree holds %d" % [n + 2, added[0], nodes])
		_screen.close()
		await _frames(3)


## A node under a player's body in the game world: not something the menu put there.
func _is_world_body(node: Node) -> bool:
	# LoadTimeline: the first shot any body fires starts its trace nodes (FcLoadTimeline.first_use), tooling, not the menu.
	# FxPool: the bots' shots borrow their quads and lights from it and it grows by the burst, as _body_nodes leaves out too.
	var path := str(node.get_path())
	return path.contains("/Game/Player") or path.contains("/LoadTimeline/") or path.contains("/FxPool/")


## Nodes under the players' bodies in the game world, which grow on their own as a held gun is used, the load timeline's, and the
## shot-fx pool's: it trims its idle shared meshes on a timer (AwSharedMeshPool.trim_secs), a shrink the menu did not cause.
func _body_nodes(node: Node) -> int:
	var total := 0
	for child in node.get_children():
		if (child.name.begins_with("Player") and child.get_parent().name == "Game") or child.name == "LoadTimeline" or child.name == "FxPool":
			total += _subtree_size(child)
		else:
			total += _body_nodes(child)
	return total


func _subtree_size(node: Node) -> int:
	var total := 1
	for child in node.get_children():
		total += _subtree_size(child)
	return total


## Tree nodes counted under each path cut to [param depth] segments, for naming where a count moved.
func _tally(node: Node, depth: int, out: Dictionary = {}, key: String = "") -> Dictionary:
	if key.count("/") < depth:
		key += "/" + str(node.name)
	out[key] = int(out.get(key, 0)) + 1
	for child in node.get_children():
		_tally(child, depth, out, key)
	return out


func _tally_diff(before: Dictionary, after: Dictionary) -> String:
	var parts: Array[String] = []
	for key: String in after:
		var d := int(after[key]) - int(before.get(key, 0))
		if d != 0:
			parts.append("%s %+d" % [key, d])
	for key: String in before:
		if not after.has(key):
			parts.append("%s %+d" % [key, -int(before[key])])
	return str(parts.slice(0, 6))

extends SceneTree
## Frozen copy of the pre-shared-class capture, kept only for real_match_avatars.gd until that is ported onto GSGameRealMatch (Nightly rsi-real-match-all-games-1).

## The real-match capture (docs/real-match-review.md): the client exactly as it ships (res://game/fc.tscn, offline, its own HUD, the shipped
## video settings or the low tier) playing a real map in free-for-all or team deathmatch with bots, one clip per weapon: first person is the
## window's own frame (HUD and all, never cropped or moved), the second view is a camera behind-right of the player, the third a map overview.
## Frames land where gs_game_visual_qa_shot.sh expects them (<out>/<item>/_frames/<weapon>/{f,t,o}_NNN.jpg), item = <map>_<mode>_<tier>.
## Each weapon also prints one REALMATCH line: the HUD's weapon name against the drawn model's name (a mismatch fails the run).
##   godot --path . --script tools/real_match.gd -- --maps m1,m2 --modes ffa,tdm --tiers default,low --weapons rifle,revolver --bots 4 [--local-packs DIR] [--poi x,y,z]

const FcPresentation := preload("../game/fc_presentation.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

## Frames per clip: spaced FRAME_GAP seconds apart so the sway and the hand settle show.
const FRAMES := 12
const FRAME_GAP := 0.2
## Settings the low tier sets (the shipped default tier sets none: it is the build's own).
const LOW_TIER := {&"fx_quality": 0, &"texture_quality": 0, &"render_scale": 0.5}
const DEFAULT_WEAPONS := "pistol,revolver,smg,rifle,shotgun,sniper,minigun,knife"
const LIVE_WAIT := 60.0

var out_dir := "screenshots/real_match"
var maps: PackedStringArray = []
var modes: PackedStringArray = ["ffa", "tdm"]
var tiers: PackedStringArray = ["default", "low"]
var weapons: PackedStringArray = DEFAULT_WEAPONS.split(",")
var bots := 4
var map_count := 2
## A folder of staged map packs (fc-dm-maps tools/stage_packs.sh: <id>/<id>.json, .bin, worlds/<id>/), mounted as delivered packs instead of fetched.
var local_packs := ""
## --poi x,y,z or --poi NAME[#N]: the third (overview) view is a close-up of this world point instead (a vehicle, a prop). A NAME is a
## stand-in id (lib/dm_carsedan) or model name; the point is the Nth (default first) matching node's global_position in the loaded world,
## because a prop record's "at" is in the map file's frame, not the world's.
var poi := Vector3.INF
var poi_name := ""
var errors := 0
var client: Node = null
const BEHIND_SPOTS: Array[Vector3] = [Vector3(1.4, 1.5, 2.2), Vector3(-1.4, 1.5, 2.2), Vector3(1.6, 1.4, -2.0), Vector3(-1.6, 1.4, -2.0), Vector3(0.0, 2.2, 1.2)]
var behind_view: SubViewport = null
var behind_camera: Camera3D = null
## Index into BEHIND_SPOTS of the side the outside camera last stood on.
var _spot := 0
var overview_view: SubViewport = null
var overview_camera: Camera3D = null
var _box := AABB()
var _box_for := 0


func _initialize() -> void:
	# `--flag=value`: a bare value after `--flag` would be taken by gs-map's drop intake for a map path (the 'not a map this game can load' error).
	var args: PackedStringArray = []
	for a in OS.get_cmdline_user_args():
		args.append_array(a.split("=", true, 1) if a.begins_with("--") else PackedStringArray([a]))
	for i in args.size():
		var next := args[i + 1] if i + 1 < args.size() else ""
		match args[i]:
			"--out": out_dir = next
			"--maps": maps = next.split(",", false)
			"--map-count": map_count = next.to_int()
			"--modes": modes = next.split(",", false)
			"--tiers": tiers = next.split(",", false)
			"--weapons", "--clips": weapons = next.split(",", false)
			"--bots": bots = next.to_int()
			"--local-packs": local_packs = next
			"--poi":
				var xyz := next.split(",")
				if xyz.size() == 3 and xyz[0].is_valid_float() and xyz[1].is_valid_float() and xyz[2].is_valid_float():
					poi = Vector3(xyz[0].to_float(), xyz[1].to_float(), xyz[2].to_float())
				elif not next.is_empty():
					poi_name = next
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	var _scratch := FcPresentation.use_scratch_settings("real_match")
	var packed := _mount_local_packs()
	if maps.is_empty() and not packed.is_empty():
		maps = packed
	var clips := 0
	for tier in tiers:
		for mode in modes:
			await _boot(tier)
			var picks := maps
			if picks.is_empty():
				picks = await _default_maps()
			for map_id in picks:
				var item := "%s_%s_%s" % [map_id, mode, tier]
				if not await _enter(map_id, mode):
					errors += 1
					printerr("real_match: %s did not reach a live match" % item)
					continue
				for weapon in weapons:
					await _clip(item, weapon)
					clips += 1
			client.queue_free()
			await process_frame
	print("VISUALQA_DONE %d clips, %d errors" % [clips, errors])
	quit(1 if errors > 0 else 0)


## Mounts every pack under [member local_packs] the way a fetched one is (`FcImportedMaps.add_mounted`), so the map draws from the pack's own
## manifest, worlds/<id>/ and bundled models exactly as a player's download does; returns the ids mounted. Path is project-relative or absolute.
func _mount_local_packs() -> PackedStringArray:
	var ids := PackedStringArray()
	if local_packs.is_empty():
		return ids
	var root := local_packs if local_packs.is_absolute_path() else ProjectSettings.globalize_path("res://").path_join(local_packs)
	for id in DirAccess.get_directories_at(root):
		var added: GSResult = FcImportedMaps.add_mounted(StringName(id), root.path_join(id))
		if added.ok:
			ids.append(id)
			print("real_match: mounted local pack %s from %s" % [id, root.path_join(id)])
		else:
			errors += 1
			printerr("real_match: local pack %s refused: %s" % [id, str(added.error)])
	if ids.is_empty():
		errors += 1
		printerr("real_match: --local-packs %s holds no mountable pack" % local_packs)
	return ids


## A fresh client at [param tier]: the build's own settings for default, the low tier's for low.
func _boot(tier: String) -> void:
	client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	client.set("offline_bots", bots)
	root.add_child(client)
	_make_views()
	var gate: Object = client.get("gate")
	var waited := 0.0
	while (gate == null or not gate.is_open()) and waited < LIVE_WAIT:
		await _seconds(0.25)
		waited += 0.25
		gate = client.get("gate")
	await _live(LIVE_WAIT)
	if tier == "low":
		while client.get("presentation") == null or client.presentation.get("settings") == null:
			await _seconds(0.25)
		var settings: Object = client.presentation.settings
		for key: StringName in LOW_TIER:
			var res: GSResult = settings.set_value(key, LOW_TIER[key])
			if not res.ok:
				errors += 1
				printerr("real_match: low tier setting %s refused: %s" % [key, str(res.error)])
		await _seconds(1.0)


func _default_maps() -> PackedStringArray:
	var out := PackedStringArray()
	for row: Variant in client.call(&"map_menu_rows"):
		var id := str((row as Dictionary).get("id", ""))
		if id.begins_with("map:") and not id.begins_with("map:surf_"):
			out.append(id.trim_prefix("map:"))
		if out.size() >= map_count:
			break
	if out.is_empty():
		errors += 1
		printerr("real_match: the map picker lists no maps")
	return out


## Changes the running client to [param map_id] under [param mode] and waits for a live match with the player alive.
func _enter(map_id: String, mode: String) -> bool:
	var changed: GSResult = await client.change_from_menu(StringName("map:" + map_id), StringName("mode:" + mode))  # "mode:" is how the menu names a mode; a bare id fell back to the map's default (free for all)
	if not changed.ok:
		printerr("real_match: change to %s failed: %s" % [map_id, str(changed.error)])
		return false
	await _seconds(2.0)
	return await _live(LIVE_WAIT)


func _live(limit: float) -> bool:
	var waited := 0.0
	while waited < limit:
		var g: Object = client.get("game")
		var p: Object = client.get("player")
		if p != null and g != null and p.is_alive() and g.match_node != null and g.match_node.state == GSMatch.State.LIVE:
			return true
		await _seconds(0.25)
		waited += 0.25
	return false


func _seconds(sec: float) -> void:
	await create_timer(sec).timeout


func _make_views() -> void:
	behind_view = _view(root.size)
	behind_camera = behind_view.get_child(0) as Camera3D
	overview_view = _view(root.size)
	overview_camera = overview_view.get_child(0) as Camera3D
	# The figures judge "in view" by the first-person camera alone, so a bot seen only here lost its carry and aim.
	if GSAddonApi.build_level("gs_player_char") >= 62:
		var frames: Script = GSHumanoidFrames
		(frames.get(&"watchers") as Array).append_array([behind_camera, overview_camera])


func _view(size: Vector2i) -> SubViewport:
	var view := SubViewport.new()
	view.size = size
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.world_3d = root.world_3d
	root.add_child(view)
	var cam := Camera3D.new()
	cam.fov = 60.0
	view.add_child(cam)
	return view


## One weapon: held, settled, then FRAMES frames of the three views and the HUD-against-model line.
func _clip(item: String, weapon: String) -> void:
	var me: Node = await _arm(weapon)
	if me == null:
		print("VISUALQA " + JSON.stringify({"item": item, "clip": weapon, "status": "skip", "why": "arsenal refused %s" % weapon}))
		return
	var dir := "%s/%s/_frames/%s" % [out_dir, item, weapon]
	DirAccess.make_dir_recursive_absolute(dir)
	for i in FRAMES:
		# A bot's kill sends the player to the kill view and back with the loadout's knife: arm again, so every frame is the live view of the weapon.
		if not _armed(me, weapon):
			me = await _arm(weapon)
			if me == null:
				errors += 1
				return
		_place_outside(me)
		await RenderingServer.frame_post_draw
		_save(dir, "f", i, root)
		_save(dir, "o", i, overview_view)
		# Behind-right shows the player as everyone else sees them (the game's own third person): the first-person body has no head, arms
		# or world-model gun on purpose, and the view model draws at the camera, so the shared world would show a floating gun.
		client._set_third_person(true)
		await _seconds(0.5)
		_place_outside(me)
		await RenderingServer.frame_post_draw
		_save(dir, "t", i, behind_view)
		client._set_third_person(false)
		await _seconds(FRAME_GAP)
	_check_hud(item, weapon, me)


## Whether [param me] is alive and holding [param weapon].
func _armed(me: Node, weapon: String) -> bool:
	if me == null or not is_instance_valid(me) or not me.is_alive() or me != client.get("player"):
		return false
	var held: Object = me.arsenal.current_def()
	return held != null and held.id == StringName(weapon)


## The live player holding [param weapon] and settled, or null when the arsenal refuses it.
func _arm(weapon: String) -> Node:
	if not await _live(LIVE_WAIT):
		return null
	var me: Node = client.get("player")
	me.health.invulnerable = true
	var given: GSResult = me.arsenal.give(StringName(weapon))
	if not given.ok:
		return null
	me.hold(int(me.arsenal.catalogue.get_def(StringName(weapon)).slot))
	await _seconds(2.0)
	return me


func _save(dir: String, tag: String, i: int, view: Viewport) -> void:
	var img: Image = view.get_texture().get_image()
	var path := "%s/%s_%03d.jpg" % [dir, tag, i]
	if img.save_jpg(path, 0.9) != OK:
		errors += 1
		printerr("real_match: cannot save %s" % path)


## The HUD's weapon name (fire-mode suffix allowed) against the drawn model: the arsenal's def for that id.
func _check_hud(item: String, weapon: String, me: Node) -> void:
	var drawn: StringName = client.view_model.equipped() if client.view_model != null else &""
	var def: Object = me.arsenal.catalogue.get_def(drawn) if drawn != &"" else null
	var held: Object = me.arsenal.current_def()
	var hud_name: String = client.hud.ammo.weapon_name if client.hud != null and client.hud.ammo != null else ""
	var want: String = def.display_name if def != null else ""
	var ok: bool = want != "" and drawn == StringName(weapon) and held != null and held.id == StringName(weapon) \
		and hud_name.to_upper().begins_with(want.to_upper())
	if not ok:
		errors += 1
	print("REALMATCH " + JSON.stringify({"item": item, "weapon": weapon, "held": str(held.id) if held != null else "", "drawn": str(drawn),
		"drawn_name": want, "hud": hud_name, "ok": ok}))


func _place_outside(me: Node) -> void:
	var feet: Vector3 = me.global_position
	var turn := Basis(Vector3.UP, float(me.global_rotation.y))
	var target := feet + Vector3(0.0, 1.1, 0.0)
	var space := (me as Node3D).get_world_3d().direct_space_state
	# Behind-right unless the map's own geometry (a car, a wall) is in the way: then the next side that is clear.
	# The spot of the last frame is tried first, so the camera does not jump between sides mid clip.
	var spot := feet + turn * BEHIND_SPOTS[_spot]
	for k in BEHIND_SPOTS.size():
		var i := (_spot + k) % BEHIND_SPOTS.size()
		var at := feet + turn * BEHIND_SPOTS[i]
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(target, at))
		if hit.is_empty():
			spot = at
			_spot = i
			break
	behind_camera.global_position = spot
	behind_camera.look_at(target)
	var box := _map_box(feet)
	var centre := box.get_center()
	var reach := maxf(box.size.length() * 0.55, 20.0)
	overview_camera.global_position = centre + Vector3(0.0, 0.8, 0.55).normalized() * reach
	overview_camera.look_at(centre)
	overview_camera.far = reach * 3.0
	var at := poi if poi_name.is_empty() else _poi_of(poi_name)
	if at != Vector3.INF:
		overview_camera.global_position = at + Vector3(4.0, 2.5, 5.0)
		overview_camera.look_at(at + Vector3(0.0, 0.8, 0.0))
		overview_camera.far = 400.0


## The world position of the prop named [param spec] ("lib/dm_carsedan", "dm_carsedan#2"): the centre of the Nth visible node in the
## loaded world whose name or whose model's name matches, or INF (with an error naming the candidates) when none does.
func _poi_of(spec: String) -> Vector3:
	var want := spec
	var nth := 0
	if "#" in spec:
		want = spec.get_slice("#", 0)
		nth = spec.get_slice("#", 1).to_int()
	want = want.get_file().get_basename().to_lower()
	var found: Array[Vector3] = []
	var seen: PackedStringArray = []
	for node: Node in root.find_children("*", "Node3D", true, false):
		var n3 := node as Node3D
		var key := String(n3.name).to_lower()
		if key.contains(want) and n3.is_visible_in_tree():
			# The outermost match only: a model's own child nodes carry its name too.
			if n3.get_parent() != null and String(n3.get_parent().name).to_lower().contains(want):
				continue
			var bounds := _node_bounds(n3)
			found.append(n3.global_transform * bounds.get_center() if bounds.size != Vector3.ZERO else n3.global_position)
		elif n3.get_parent() != null and String(n3.get_parent().name).to_lower() == "props" and seen.size() < 12:
			seen.append(String(n3.name))
	if nth < found.size():
		print("real_match: poi %s -> %d matches, using #%d at %s" % [spec, found.size(), nth, found[nth]])
		return found[nth]
	errors += 1
	printerr("real_match: poi '%s' matched %d nodes (wanted #%d); props nodes seen: %s" % [spec, found.size(), nth, seen])
	return Vector3.INF


## [param n]'s meshes' bounds in its own space.
func _node_bounds(n: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for m: Node in n.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		var t := n.global_transform.affine_inverse() * mi.global_transform
		var b := t * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


## The level's bounds, found once per map: every large mesh drawn in the world layer.
func _map_box(feet: Vector3) -> AABB:
	var map: Object = client.game.map if client.game != null else null
	var id: int = map.get_instance_id() if map != null else 0
	if id == _box_for and _box.size != Vector3.ZERO:
		return _box
	var box := AABB(feet - Vector3.ONE * 10.0, Vector3.ONE * 20.0)
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.layers & 1 == 0 or mesh.mesh == null or not mesh.is_visible_in_tree():
			continue
		var bounds := mesh.global_transform * mesh.get_aabb()
		if bounds.size.length() > 6.0:
			box = box.merge(bounds)
	_box = box
	_box_for = id
	return box

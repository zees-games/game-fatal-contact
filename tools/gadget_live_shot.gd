extends SceneTree

## The thermal sight, the claymore, the launcher lock and the launchers in a real offline match, on a GPU box:
## `tools/gpu.sh shot <tree> xvfb-run -a godot --path . --resolution 1280x720 --fixed-fps 60 --script tools/gadget_live_shot.gd`.
## Writes screenshots/gadgets/*.png and fails when the mine does not trip, a lock is not taken or a round does not go off.

const FcPresentation := preload("../game/fc_presentation.gd")
const OUT := "res://screenshots/gadgets"

var client: Node = null
var me: Node = null
var bot: Node = null
var _failed := 0
var _booms: Array = []


func _initialize() -> void:
	var _scratch := FcPresentation.use_scratch_settings("gadget_live_shot")
	client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	client.set("offline_bots", 1)
	root.add_child(client)
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var _err := root.get_texture().get_image().save_png(ProjectSettings.globalize_path("%s/%s.png" % [OUT, name]))


func _say(ok: bool, what: String) -> void:
	_failed += 0 if ok else 1
	print("gadgets: %s %s" % ["ok" if ok else "FAIL", what])


func _run() -> void:
	var _dir_made := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	await _frames(60 * 20)
	me = client.get("player")
	me.health.invulnerable = true
	for id: Variant in client.get("_bots"):
		bot = client.get("_bots")[id]
		bot.set_meta(&"bot_scripted", true)
	var game: Node = client.get("game")
	var _c: int = game.projectiles.detonated.connect(func(at: Vector3, spawn: GSWeaponSpawn) -> void:
		_booms.append([spawn.id, at]))
	_open_view()
	await _thermal()
	await _claymore()
	await _lock(game, &"javelin", &"tank", 0.0)
	await _lock(game, &"stinger", &"heli", 12.0)
	await _launcher(&"carl_gustaf", &"", 0.0, "carl")
	await _launcher(&"mgl_m32", &"", 8.0, "mgl")
	await _launcher(&"mgl_m32", &"ammo_illum", 45.0, "illum")
	print("gadgets: %d failed" % _failed)
	quit(1 if _failed > 0 else 0)


func _arm(gun: StringName, mount: StringName = &"", attachment: StringName = &"") -> bool:
	var _given: GSResult = me.arsenal.give(gun)
	var def: GSWeaponDef = me.arsenal.catalogue.get_def(gun)
	if def == null:
		_say(false, "%s is in the catalogue" % gun)
		return false
	if attachment != &"":
		var fitting := GSWeaponFitting.make(def.id)
		fitting.fit(mount, attachment)
		var fitted: GSResult = me.arsenal.fit(def.slot, fitting)
		_say(fitted.ok, "%s takes %s %s" % [gun, attachment, "" if fitted.ok else str(fitted.error)])
	me.arsenal.equip(def.slot)
	await _frames(150)
	var held: bool = me.arsenal.current() != null and me.arsenal.current().def.id == gun
	_say(held, "%s is in hand" % gun)
	return held


func _pull() -> void:
	Input.action_press(&"arena_fire")
	await _frames(3)
	Input.action_release(&"arena_fire")


func _look(yaw: float, pitch: float) -> void:
	client.get("_sampler").look_at_angles(yaw, pitch)


func _ahead(metres: float) -> Vector3:
	return me.controller.state.position + _dir(me.controller.state.yaw) * metres


static func _dir(yaw: float) -> Vector3:
	return Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(yaw))


func _open_view() -> void:
	var from: Vector3 = me.controller.state.position + Vector3.UP * 1.5
	var best := 0.0
	var yaw := 0.0
	for i in 24:
		var a := i * 15.0
		var hit: Variant = client.get("game").combat.trace.ray(from, _dir(a), 80.0)
		var run: float = hit.distance if hit.ok() else 80.0
		if run > best:
			best = run
			yaw = a
	_look(yaw, 0.0)
	print("gadgets: open view %.0f m at yaw %.0f" % [best, yaw])


func _thermal() -> void:
	var gun: StringName = &""
	for def: GSWeaponDef in [me.arsenal.catalogue.get_def(&"m4a1"), me.arsenal.catalogue.get_def(&"rifle"), me.arsenal.catalogue.get_def(&"sniper")]:
		if def != null and def.mounts.has(&"optic"):
			gun = def.id
			break
	var yaw: float = me.controller.state.yaw
	bot.health.invulnerable = true
	bot.controller.teleport(_ahead(18.0) + Vector3.UP * 0.1, yaw + 180.0, 0.0)
	if not await _arm(gun, &"optic", &"thermal"):
		return
	await _save("thermal_hip")
	Input.action_press(&"arena_aim")
	await _frames(90)
	await _save("thermal_aimed")
	var pictures := client.find_children("*", "ColorRect", true, false).filter(func(n: Node) -> bool:
		return n.get_script() != null and str(n.get_script().resource_path).ends_with("fc_thermal_hud.gd"))
	var picture: ColorRect = pictures[0] if not pictures.is_empty() else null
	_say(picture != null and picture.is_visible_in_tree() and picture.get_index() > client.get("hud").scope.get_index(), "the thermal picture is drawn over the scope while aimed")
	Input.action_release(&"arena_aim")
	await _frames(40)


func _claymore() -> void:
	var yaw: float = me.controller.state.yaw
	bot.controller.teleport(_ahead(-12.0) + Vector3.UP * 0.1, yaw, 0.0)
	if not await _arm(&"claymore"):
		return
	_look(yaw, -35.0)
	await _frames(20)
	_booms.clear()
	await _pull()
	await _frames(90)
	await _save("claymore_laid")
	_look(yaw, -15.0)
	await _frames(90)
	_say(_booms.is_empty(), "the claymore waits (%s)" % str(_booms))
	bot.health.invulnerable = false
	var was: float = bot.health.health
	bot.controller.teleport(_ahead(4.0) + Vector3.UP * 0.1, yaw + 180.0, 0.0)
	for i in 120:
		await process_frame
		if not _booms.is_empty():
			break
	await _save("claymore_tripped")
	await _frames(30)
	_say(not _booms.is_empty() and _booms[0][0] == &"claymore", "the claymore trips on a body in its arc (%s)" % str(_booms))
	_say(not bot.is_alive() or bot.health.health < was, "and hurts it (health %.0f of %.0f)" % [bot.health.health, was])
	await _frames(400)
	bot.health.invulnerable = true


func _lock(game: Node, gun: StringName, vehicle_id: StringName, up: float) -> void:
	if not game.vehicles_on:
		game.vehicles_on = true
		game.sync_vehicles()
	if game.vehicles != null and game.vehicles.spawner == null:
		game.vehicles.build()
	if game.vehicles == null or game.vehicles.spawner == null:
		_say(false, "%s: the match has no vehicle spawner" % gun)
		return
	var yaw: float = me.controller.state.yaw
	var at: Vector3 = _ahead(22.0) + Vector3.UP * (up + 1.0)
	var made: Variant = game.vehicles.spawner.spawn(vehicle_id, at)
	# Held where it spawned: this is the lock being tried, not the ground under a windowed offline match.
	for vehicle: Object in game.vehicles.all_vehicles():
		if vehicle.node != null:
			vehicle.node.set(&"freeze", true)
	await _frames(30)
	var target: Node3D = null
	for vehicle: Object in game.vehicles.all_vehicles():
		if vehicle.node != null:
			target = vehicle.node
	if target == null:
		_say(false, "%s: a %s spawned (%s)" % [gun, vehicle_id, str(made)])
		return
	if not await _arm(gun):
		return
	Input.action_press(&"arena_aim")
	for i in 240:
		if is_instance_valid(target):
			var to: Vector3 = target.global_position - client.get("player").camera.global_position
			_look(rad_to_deg(atan2(-to.x, -to.z)), rad_to_deg(asin(to.normalized().y)))
		await process_frame
	var huds := client.find_children("*", "Control", true, false).filter(func(n: Node) -> bool:
		return n.get_script() != null and str(n.get_script().resource_path).ends_with("fc_lock_hud.gd"))
	var locked: int = huds[0].get("_locked") if not huds.is_empty() else 0
	_say(locked != 0, "%s locks the %s (mark %d)" % [gun, vehicle_id, locked])
	await _save("%s_locked" % gun)
	_booms.clear()
	await _pull()
	await _frames(45)
	await _save("%s_flying" % gun)
	for i in 600:
		await process_frame
		if not _booms.is_empty():
			break
	await _save("%s_hit" % gun)
	var near := 9999.0
	if not _booms.is_empty() and is_instance_valid(target):
		near = (_booms[0][1] as Vector3).distance_to(target.global_position)
	_say(near < 6.0, "%s's missile goes off at the %s (%.1f m away, %s)" % [gun, vehicle_id, near, str(_booms)])
	Input.action_release(&"arena_aim")
	for vehicle: Object in game.vehicles.all_vehicles():
		game.vehicles.spawner.remove(vehicle.instance_id, &"test")
	await _frames(120)


func _launcher(gun: StringName, attachment: StringName, pitch: float, label: String) -> void:
	var yaw: float = me.controller.state.yaw
	bot.controller.teleport(_ahead(-12.0) + Vector3.UP * 0.1, yaw, 0.0)
	if not await _arm(gun, &"ammo", attachment):
		return
	_look(yaw, pitch)
	await _frames(20)
	_booms.clear()
	await _pull()
	await _frames(12)
	await _save("%s_fired" % label)
	for i in 600:
		await process_frame
		if not _booms.is_empty():
			break
	_say(not _booms.is_empty(), "%s's round goes off (%s)" % [label, str(_booms)])
	await _frames(8)
	await _save("%s_boom" % label)
	await _frames(240)
	await _save("%s_after" % label)
	_look(yaw, 0.0)

extends SceneTree

## Films shots fired in the offline client: the smoke off the barrel and the gun's kick, from the hip, aimed, and on a bot.
## Every frame is 1/60 s ("--fixed-fps 60"), so a frame's number is its time on any machine. Per gun and view: one shot
## (frames 0 to 40 after the trigger), a held burst, and the wait after it. `tools/gun_feel_shot.sh rifle,sniper` writes
## screenshots/gun_feel/<gun>_<view>_<step>.png and one contact sheet a gun and view.
## Fails when an aimed gun does not come back to its sight line after the shot.

const FcPresentation := preload("../game/fc_presentation.gd")
const OUT := "res://screenshots/gun_feel"
const BURST_FRAMES := 150
const SINGLE_AT: PackedInt32Array = [0, 2, 4, 7, 12, 20, 40]
const AFTER_AT: PackedInt32Array = [10, 40, 90]
const SIGHT_SLIP_M := 0.001

var client: Node = null
var _failed := 0
## The aimed gun's place before the shot, and the furthest the shot took it from there, metres.
var _rest := Transform3D.IDENTITY
var _moved := 0.0


func _initialize() -> void:
	var _scratch := FcPresentation.use_scratch_settings("gun_feel_shot")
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


func _run() -> void:
	var _dir := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var guns: PackedStringArray = OS.get_cmdline_user_args()[0].split(",", false)
	await _frames(60 * 20)
	var me: Node = client.get("player")
	me.health.invulnerable = true
	var bot: Node = null
	for id: Variant in client.get("_bots"):
		bot = client.get("_bots")[id]
		bot.set_meta(&"bot_scripted", true)
		bot.health.invulnerable = true
	_open_view(me)
	for gun in guns:
		await _arm(me, gun)
		await _film(me, gun, "hip")
		Input.action_press(&"arena_aim")
		await _frames(50)
		var rest := _sight(me)
		_rest = rest
		_moved = 0.0
		await _film(me, gun, "ads")
		await _frames(60)
		var slip := rest.origin.distance_to(_sight(me).origin)
		var turned := rad_to_deg(rest.basis.get_rotation_quaternion().angle_to(_sight(me).basis.get_rotation_quaternion()))
		# A gun that never moved would pass the slip check without having been kicked.
		var ok := slip < SIGHT_SLIP_M and turned < 0.1 and _moved > SIGHT_SLIP_M
		_failed += 0 if ok else 1
		print("gun_feel: %s aimed rest %s, kicked %.4f m, slipped %.5f m, turned %.3f deg" % [
				"ok" if ok else "FAIL", gun, _moved, slip, turned])
		Input.action_release(&"arena_aim")
		await _frames(40)
		if bot != null:
			await _film_bot(me, bot, gun)
	quit(1 if _failed > 0 else 0)


## The gun in the camera's space.
func _sight(me: Node) -> Transform3D:
	var gun: Node3D = me.weapons.view_model().barrel_node()
	return me.camera.global_transform.affine_inverse() * gun.global_transform


func _arm(who: Node, gun: String) -> void:
	var _given: GSResult = who.arsenal.give(StringName(gun))
	who.arsenal.equip(who.arsenal.catalogue.get_def(StringName(gun)).slot)
	await _frames(130)
	print("gun_feel: %s holds %s" % [who.name, who.arsenal.current().def.id])


## Turns the player down the longest open line, so the smoke is seen against the map and not a wall at the muzzle.
func _open_view(me: Node) -> void:
	var from: Vector3 = me.controller.state.position + Vector3.UP * 1.5
	var best := 0.0
	var yaw := 0.0
	for i in 24:
		var a := i * 15.0
		var hit: Variant = client.get("game").combat.trace.ray(from, _dir(a), 60.0)
		var run: float = hit.distance if hit.ok() else 60.0
		if run > best:
			best = run
			yaw = a
	client.get("_sampler").look_at_angles(yaw, 0.0)


static func _dir(yaw: float) -> Vector3:
	return Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(yaw))


## The local gun: one shot frame by frame, then the trigger held.
func _film(me: Node, gun: String, view: String) -> void:
	await _fire(me, gun, view, func(down: bool) -> void:
		if down:
			Input.action_press(&"arena_fire")
		else:
			Input.action_release(&"arena_fire"))


func _fire(who: Node, gun: String, view: String, trigger: Callable) -> void:
	var slot: Variant = who.arsenal.current()
	slot.magazine = slot.def.magazine
	await _save("%s_%s_a_rest" % [gun, view])
	var before: int = who.weapons.fire_seq
	trigger.call(true)
	for i in 90:
		await process_frame
		if who.weapons.fire_seq != before:
			break
	if who.weapons.fire_seq == before:
		print("gun_feel: FAIL %s %s did not fire" % [gun, view])
		_failed += 1
	trigger.call(false)
	var at := 0
	for frame in SINGLE_AT:
		await _frames(frame - at)
		at = frame
		if view == "ads":
			_moved = maxf(_moved, _rest.origin.distance_to(_sight(who).origin))
		await _save("%s_%s_b_single_%02d" % [gun, view, frame])
	await _frames(60)
	if slot.def.fire_mode != GSWeaponDef.Fire.AUTO:
		return
	trigger.call(true)
	for part in 3:
		await _frames(BURST_FRAMES / 3)
		slot.magazine = maxi(slot.magazine, 5)
		await _save("%s_%s_c_burst_%d" % [gun, view, part])
	trigger.call(false)
	at = 0
	for frame in AFTER_AT:
		await _frames(frame - at)
		at = frame
		await _save("%s_%s_d_after_%02d" % [gun, view, frame])
	_smoke_seen(gun, view)
	await _frames(120)


## Says how much smoke hangs, on the gun's own layer and in the world, and fails when a burst left none.
func _smoke_seen(gun: String, view: String) -> void:
	var smoke := AwFxPool.barrel_smoke(root.find_children("*", "Node", true, false).filter(func(n: Node) -> bool: return n is AwShotFx)[0])
	var mine := view != "bot"
	print("gun_feel: %s %s smoke after the burst: %d puffs" % [gun, view, smoke.count(mine)])
	_failed += 0 if smoke.count(mine) > 0 else 1


## The bot stands side-on 2.2 m ahead of the player and fires across the frame.
func _film_bot(me: Node, bot: Node, gun: String) -> void:
	var yaw: float = me.controller.state.yaw
	var spot: Vector3 = me.controller.state.position + _dir(yaw) * 2.2
	bot.controller.teleport(spot + Vector3.UP * 0.05, yaw + 90.0, 0.0)
	_order(bot, yaw + 90.0, false)
	await _arm(bot, gun)
	# The player's own gun out of the frame: the knife.
	var held: int = me.arsenal.current().def.slot
	me.arsenal.equip(me.arsenal.catalogue.get_def(&"knife").slot)
	await _frames(60)
	await _fire(bot, gun, "bot", func(down: bool) -> void: _order(bot, yaw + 90.0, down))
	bot.controller.teleport(spot - _dir(yaw) * 5.0, yaw, 0.0)
	me.arsenal.equip(held)


func _order(bot: Node, yaw: float, trigger: bool) -> void:
	var move := GSFpsCommand.new()
	move.yaw = yaw
	var fire := GSWeaponCommand.new()
	fire.yaw = yaw
	fire.set_button(GSWeaponCommand.BUTTON_ATTACK, trigger)
	bot.set_meta(&"bot_move", move)
	bot.set_meta(&"bot_fire", fire)

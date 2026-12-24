extends SceneTree

## Photographs health bars and name tags: three bots in a row at full, half and nearly no health
## with both tags "always", then the cursor-only setting. tools/screenshot_tags.sh -> screenshots/tags_*.png

const FcPresentation := preload("../game/fc_presentation.gd")

const OUT_DIR := "res://screenshots"
const DISTANCE := 5.0
const SPREAD := 1.7
const CHEST := 1.1
const LOAD_CAP_SEC := 400.0

var client: Node = null
var _bots: Array = []
var _seq := GSShotSeq.new()


func _initialize() -> void:
	var _scratch := FcPresentation.use_scratch_settings("screenshot_tags")
	var scene: PackedScene = load("res://game/fc.tscn")
	client = scene.instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	root.add_child(client)
	_run.call_deferred()


func _wait(sec: float) -> void:
	await create_timer(sec, true, false, true).timeout


static func _dir_of(yaw_deg: float) -> Vector3:
	var r := deg_to_rad(yaw_deg)
	return Vector3(-sin(r), 0.0, -cos(r))


func _clear(from: Vector3, dir: Vector3, limit: float) -> float:
	var hit = client.get("game").combat.trace.ray(from, dir, limit)
	return hit.distance if hit.ok() else limit


func _floor_under(at: Vector3, floor_y: float) -> bool:
	var hit = client.get("game").combat.trace.ray(at + Vector3.UP, Vector3.DOWN, 2.0)
	return hit.ok() and absf(hit.point.y - floor_y) < 0.4


## Waits until the loading cover has been gone for two seconds; false when it never leaves.
func _loaded() -> bool:
	var clear_since := -1
	var until := Time.get_ticks_msec() + int(LOAD_CAP_SEC * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame
		var gate = client.get("gate")
		var up: bool = gate == null or not gate.is_open() or gate.is_cover_showing() or client.get("_bots").size() < 3
		if up:
			clear_since = -1
		elif clear_since < 0:
			clear_since = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - clear_since > 2000:
			return true
	return false


## Stands three bots in a row across the view, facing the player; returns the yaw the player must face.
func _stage() -> float:
	var me = client.get("player")
	var bots: Dictionary = client.get("_bots")
	for id in bots:
		var bot = bots[id]
		bot.set_meta(&"bot_scripted", true)
		bot.set_meta(&"bot_move", GSFpsCommand.new())
		bot.set_meta(&"bot_fire", GSWeaponCommand.new())
		bot.health.invulnerable = true
		if _bots.size() < 3 and bot.is_alive():
			_bots.append(bot)
	me.health.invulnerable = true
	var feet: Vector3 = me.controller.state.position
	var chest := feet + Vector3.UP * CHEST
	var looking: float = me.controller.state.yaw
	for step in range(24):
		var yaw := looking + floorf(float(step + 1) / 2.0) * 15.0 * (1.0 if step % 2 == 0 else -1.0)
		var dir := _dir_of(yaw)
		var side := _dir_of(yaw + 90.0)
		var ok := true
		for i in 3:
			var spot := feet + dir * DISTANCE + side * (float(i - 1) * SPREAD)
			if _clear(chest, (spot + Vector3.UP * CHEST - chest).normalized(), DISTANCE + 1.0) < DISTANCE or not _floor_under(spot, feet.y):
				ok = false
		if not ok:
			continue
		for i in _bots.size():
			var spot := feet + dir * DISTANCE + side * (float(i - 1) * SPREAD)
			_bots[i].controller.teleport(spot + Vector3.UP * 0.05, yaw + 180.0, 0.0)
		return yaw
	push_error("screenshot_tags: no clear row ahead of the player")
	return looking


func _shot(name: String) -> void:
	await process_frame
	await process_frame
	var path := ProjectSettings.globalize_path("%s/tags_%s.png" % [OUT_DIR, name])
	root.get_texture().get_image().save_png(path)
	await _seq.record(self, path)
	print(path)


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	if not await _loaded():
		push_error("screenshot_tags: the loading cover never left")
		quit(1)
		return
	var yaw := _stage()
	client.get("_sampler").look_at_angles(yaw, 0.0)
	var settings = client.get("presentation").settings
	var fractions := [1.0, 0.5, 0.12]
	for mode in ["always", "hover"]:
		var _a = settings.set_value(&"name_tags", mode)
		var _b = settings.set_value(&"health_bars", mode)
		for i in _bots.size():
			var bot = _bots[i]
			bot.health.health = bot.health.max_health * float(fractions[i])
		# Each bot's tag eases to its health: wait it out, and keep the bots in place.
		await _wait(2.5)
		await _shot(mode)
	await _crowd(yaw)
	quit()


## Stands the bots [param ahead] metres in front along [param yaw], [param apart] metres from each other sideways and [param deep] in depth.
func _place(yaw: float, ahead: float, apart: float, deep: float) -> void:
	var feet: Vector3 = client.get("player").controller.state.position
	for i in _bots.size():
		var spot := feet + _dir_of(yaw) * (ahead + deep * i) + _dir_of(yaw + 90.0) * (float(i - 1) * apart)
		_bots[i].controller.teleport(spot + Vector3.UP * 0.05, yaw + 180.0, 0.0)


## The tags against each other, at arm's length, down the sights and behind the hands (fc-footage-1217-hud): each with the sweep's
## switch and the plate's cap at their defaults, the bunch once more without the sweep.
func _crowd(yaw: float) -> void:
	var settings = client.get("presentation").settings
	var _a = settings.set_value(&"name_tags", "always")
	var _b = settings.set_value(&"health_bars", "always")
	var rules: GDScript = load("res://game/fc_name_tag_rules.gd")
	var game = client.get("game")
	for rule: String in ["enemy_bar_mode", "enemy_name_mode"]:
		game.movement_rules[rule] = 2.0
	var look = client.get("_sampler")
	_place(yaw, 4.0, 0.35, 0.8)
	await _wait(1.5)
	await _shot("bunched")
	rules.set(&"declutter", false)
	await _wait(0.6)
	await _shot("bunched_all")
	rules.set(&"declutter", true)
	_place(yaw, 1.3, 1.2, 0.0)
	await _wait(1.0)
	await _shot("close")
	# Looking up brings the tag down onto the gun and the hands.
	for pitch: float in [15.0, 30.0]:
		look.look_at_angles(yaw, pitch)
		await _wait(0.6)
		await _shot("hands_%d" % int(pitch))
	var arsenal = client.get("player").arsenal
	for slot: int in arsenal._slots.keys():
		var _e = arsenal.equip(slot)
		await _wait(1.2)
		await _shot("slot_%d" % slot)
	# The last slot is the grenade: higher still, so the plate lands behind it.
	for pitch: float in [36.0, 40.0]:
		look.look_at_angles(yaw, pitch)
		await _wait(0.6)
		await _shot("grenade_%d" % int(pitch))
	look.look_at_angles(yaw, 0.0)
	_place(yaw, 5.0, 1.7, 0.0)
	var _r = arsenal.equip(3)
	await _wait(1.5)
	Input.action_press(preload("../game/fc_bindings.gd").AIM)
	await _wait(0.8)
	await _shot("ads")
	Input.action_release(preload("../game/fc_bindings.gd").AIM)

extends "real_match_avatars.gd"

## Films other players' reloads in a real match, one clip per weapon and distance: f = the player's own eye, t and o = cameras beside the bot.
## The remote LOD and the animation gate stay ON (real_match_avatars.gd turns them off): a thinned gun standing still is what this films.
## RELOADMATCH lines: per clip, how far the drawn gun's reload got against the reload the bot really ran.

const RL_FRAMES := 72
## Metres from the player: one bot close by, one past the crowd's LOD_FAR.
const RANGES: Dictionary[String, float] = {"near": 10.0, "far": 36.0}


func _run() -> void:
	var _scratch := FcPresentation.use_scratch_settings("real_match_reloads")
	var clips := 0
	await _boot("default")
	for map_id in maps:
		if not await _enter(map_id, modes[0]):
			errors += 1
			continue
		_prepare_capture()
		FcPlayerState.anim_gate_enabled = true
		FcPlayerState.present_lod_enabled = true
		_outside_skips_own_hands(client.get("player"))
		for weapon in weapons:
			for label: String in RANGES:
				await _reload_clip("%s_%s" % [map_id, modes[0]], weapon, label)
				clips += 1
	print("VISUALQA_DONE %d clips, %d errors" % [clips, errors])
	quit(1 if errors > 0 else 0)


## Puts the player [param metres] from [param bot] with a clear line to it, facing it. False when the level has no such spot.
func _watch_from(bot: Node3D, metres: float) -> bool:
	var me: Node3D = client.get("player")
	var chest := bot.global_position + Vector3(0.0, 1.0, 0.0)
	var at := _clear_spot(bot.global_position, _front_heading(bot) + 0.6, metres, 0.3, chest, Vector3.INF)
	if at.distance_to(chest) < metres * 0.75:
		return false
	var to := chest - (at + Vector3(0.0, 1.2, 0.0))
	me.controller.teleport(at, atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	return true


func _pick(metres: float) -> Node:
	for attempt in 40:
		var all: Array = (client.get(&"_bots") as Dictionary).values()
		all.shuffle()
		for b: Variant in all:
			if b != null and is_instance_valid(b) and b.is_alive() and b.get(&"held") != null and _on_foot(b) and _watch_from(b, metres):
				return b
		await _seconds(0.5)
	return null


func _reload_clip(item: String, weapon: String, label: String) -> void:
	if not await _live(LIVE_WAIT):
		errors += 1
		return
	client.player.health.invulnerable = true
	var bot := await _pick(RANGES[label])
	if bot == null:
		errors += 1
		printerr("real_match_reloads: no bot with a clear line at %s" % label)
		return
	bot.health.invulnerable = true
	var arsenal: Object = bot.arsenal
	var def: Object = arsenal.catalogue.get_def(StringName(weapon))
	arsenal.give(StringName(weapon))
	bot.hold(int(def.slot))
	await _seconds(1.0)
	var clip := "%s_%s" % [weapon, label]
	var dir := "%s/%s/_frames/%s" % [out_dir, item, clip]
	DirAccess.make_dir_recursive_absolute(dir)
	var ran := 0
	var thinned := 0
	var ticking := 0
	var blend := 0.0
	var clock := 0.0
	var metres := 0.0
	for i in RL_FRAMES:
		if not is_instance_valid(bot) or not bot.is_alive():
			break
		var slot: Object = arsenal.current()
		if slot != null and slot.def.id != StringName(weapon):
			bot.hold(int(def.slot))
		elif slot != null and i == 6:
			slot.magazine = 0
			arsenal.begin_reload(Engine.get_physics_frames())
		_watch_from(bot, RANGES[label])
		_hide_flashes(bot)
		_aim_orbit(bot, i)
		_aim_opponent(bot, i)
		await RenderingServer.frame_post_draw
		_save(dir, "f", i, root)
		_save(dir, "t", i, behind_view)
		_save(dir, "o", i, overview_view)
		var gun: Variant = bot.held.get(&"model") if bot.held.get(&"model") != null else bot.held
		metres = maxf(metres, bot.global_position.distance_to(client.player.global_position))
		thinned += int(bot.get(&"_held_thin"))
		ticking += int(gun.is_ticking())
		if arsenal.is_reloading():
			ran += 1
			blend = maxf(blend, float(gun.get(&"_reload_blend")))
			clock = maxf(clock, float(gun.get(&"_reload_time")))
	print("RELOADMATCH " + JSON.stringify({"item": item, "clip": clip, "metres": snappedf(metres, 0.1), "reload_frames": ran, "thin_frames": thinned,
		"ticking_frames": ticking, "blend": snappedf(blend, 0.01), "reload_s": snappedf(clock, 0.01), "mirrored": bot.get(&"mirrored"),
		"ok": ran > 0 and blend > 0.9}))

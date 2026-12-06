extends SceneTree

## The standalone flow: the real Fatal Contact scene offline, a bot kills the local player, frames saved at
## death + 1 s, +3 s (kill view) and at match end (final killcam). Run: tools/solo_killview.sh [outdir]
## Exit 1 when the kill view never started. `tools/solo_killview.sh <dir> seq` also saves the kill view as a clip's
## frames, kill_NNN.png at SEQ_FPS from the death on (for gs_game_visual_judge.sh, which judges clips, not stills).

const FcContent := preload("res://game/fc_content.gd")
const SEQ_FPS := 15.0
const SEQ_SEC := 6.0  # the cap; the clip ends with the kill view
## How long the killer fires before the kill, and how long each strafe leg lasts.
const FIRE_SEC := 4.0
const STRAFE_SEC := 1.0

var _out := "res://screenshots/solo_killview"
var _client: Node = null
var _final := false
var _seq := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out = args[0]
	_final = args.size() > 1 and args[1] == "final"
	_seq = args.size() > 1 and args[1] == "seq"
	DirAccess.make_dir_recursive_absolute(_out)
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("mouse_capture_override", true)
	root.add_child(_client)
	_run.call_deferred()


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _shot(name: String) -> void:
	var image := root.get_texture().get_image()
	var _e := image.save_png("%s/%s.png" % [_out, name])
	print("saved ", name)


func _run() -> void:
	var live := false
	var gm: Object = _client.get("game")
	while gm == null or gm.match_node == null:
		await _wait(0.1)
		gm = _client.get("game")
	gm.match_node.rules.warmup_sec = 0.0
	gm.match_node.rules.countdown_sec = 0.0
	gm.match_node.rules.min_players = 1
	gm.match_node.rules.score_limit = 1 if _final else 2
	for i in 1200:
		await _wait(0.1)
		var p: Object = _client.get("player")
		var g: Object = _client.get("game")
		if p != null and g != null and p.is_alive() and g.match_node != null and g.match_node.state == GSMatch.State.LIVE:
			live = true
			break
	if not live:
		push_error("the match never went live")
		quit(1)
		return
	var game = _client.get("game")
	var me = _client.get("player")
	var bots: Dictionary = _client.get("_bots")
	for id in bots:
		bots[id].set_meta(&"bot_scripted", true)
		bots[id].set_meta(&"bot_move", GSFpsCommand.new())
	await _wait(4.0)
	if _final:
		await _run_final(gm, me, bots)
		return
	var killer: Object = await _with_clear_view(game, me, bots)
	# The killer fires for real before the kill, strafing, so the replay holds shots (flash, recoil) and a moving eye.
	await _fire_at(killer, me, FIRE_SEC)
	# Harmless behind the loading cover (FcGame.can_be_harmed), so keep trying until it lifts.
	for i in 60:
		game.combat.apply_damage(_lethal(game, killer, me))
		if not me.is_alive():
			break
		await _wait(1.0)
	killer.set_meta(&"bot_fire", GSWeaponCommand.new())
	# Stand still facing the body: a fresh command's yaw 0 would swing the replayed eye to a wall after the kill.
	_aim_at(killer, me)
	print("killed: alive=", me.is_alive(), " by ", _held_id(killer))
	if _seq:
		await _run_seq()
		return
	await _wait(1.0)
	_shot("death_plus_1")
	await _wait(2.0)
	_shot("death_plus_3")
	await _wait(1.5)
	_shot("death_plus_4_5")
	await _wait(1.5)
	_shot("death_plus_6")
	var kv = _client.get("killview")
	print("killview active=", kv.is_active() if kv != null else "none")
	var started: bool = kv != null and kv.is_active()
	for i in 100:
		await _wait(0.1)
		if me.is_alive():
			break
	print("respawned alive=", me.is_alive())
	game.combat.apply_damage(_lethal(game, killer, me))
	print("second kill: alive=", me.is_alive())
	await _wait(2.0)
	_shot("end_plus_2")
	await _wait(2.0)
	_shot("end_plus_4")
	print("match state ", game.match_node.state)
	quit(0 if started else 1)


## The bot farthest (within 25 m) along an unobstructed line to [param me], so the replayed eye does not stare at a pillar.
func _with_clear_view(game: Object, me: Object, bots: Dictionary) -> Object:
	var best: Object = null
	var best_d := -1.0
	var trace: Variant = game.combat.trace
	for id in bots:
		var b: Object = bots[id]
		var from: Vector3 = (b as Node3D).global_position + Vector3(0.0, 1.6, 0.0)
		var to: Vector3 = (me as Node3D).global_position + Vector3(0.0, 1.6, 0.0)
		var d := from.distance_to(to)
		if d > 25.0 or d < 4.0 or not (trace as GSTrace).line_of_sight(from, to) or not _open_ahead(trace as GSTrace, from, to):
			continue
		if d > best_d:
			best_d = d
			best = b
	if best == null:
		best = bots[bots.keys()[0]]
		best_d = await _place_in_view(game, me, best)
	print("killer distance ", best_d, " killer ", (best as Node3D).global_position, " me ", (me as Node3D).global_position)
	_aim_at(best, me)
	_aim_at(me, best)
	await _wait(9.0)
	return best


## Stands [param bot] on open ground with a clear line to [param me], so a map with no such bot still has a killer in view.
func _place_in_view(game: Object, me: Object, bot: Object) -> float:
	var trace := game.combat.trace as GSTrace
	var eye := Vector3(0.0, 1.6, 0.0)
	var at: Vector3 = (me as Node3D).global_position
	for d: float in [12.0, 9.0, 6.0]:
		for k in 12:
			var spot := at + Vector3(0.0, 0.0, d).rotated(Vector3.UP, k * TAU / 12.0)
			if trace.line_of_sight(spot + eye, at + eye) and trace.line_of_sight(spot + eye, spot - Vector3(0.0, 1.0, 0.0)) == false and _open_ahead(trace, spot + eye, at + eye):
				bot.controller.teleport(spot)
				await _wait(2.0)
				return d
	print("no open spot with a clear line to the player")
	return -1.0


## True when a fan of rays within 30 degrees of the line to [param to] runs free for 6 m, so the replayed eye looks across open ground, not along a wall.
func _open_ahead(trace: GSTrace, eye: Vector3, to: Vector3) -> bool:
	var ahead := to - eye
	ahead.y = 0.0
	ahead = ahead.normalized() * minf(6.0, ahead.length() - 1.5)
	for deg: float in [-30.0, -15.0, 0.0, 15.0, 30.0]:
		var q := PhysicsRayQueryParameters3D.create(eye, eye + ahead.rotated(Vector3.UP, deg_to_rad(deg)), 0xFFFFFFFF)
		if not root.world_3d.direct_space_state.intersect_ray(q).is_empty():
			return false
	return true


## Turns [param who] to face [param target] before the shot, so the replayed eye looks at the victim and not a wall.
func _aim_at(who: Object, target: Object) -> void:
	var d: Vector3 = (target as Node3D).global_position - (who as Node3D).global_position
	var yaw := rad_to_deg(atan2(-d.x, -d.z))
	who.controller.state.yaw = yaw
	who.controller.state.pitch = 0.0
	var hold := GSFpsCommand.new()
	hold.yaw = yaw
	who.set_meta(&"bot_move", hold)
	if who.get(&"view_now") != null:
		who.set(&"view_now", Vector2(yaw, 0.0))


## Holds [param killer]'s trigger on [param target] for [param sec] seconds, strafing left and right, so the kill view's
## recording has real shots (fire count, recoil) and a moving eye, as a bot's kill in a match has.
func _fire_at(killer: Object, target: Object, sec: float) -> void:
	var steps := int(sec / STRAFE_SEC)
	for i in steps:
		_aim_at(killer, target)
		var move: GSFpsCommand = killer.get_meta(&"bot_move")
		move.move = Vector2(1.0 if i % 2 == 0 else -1.0, 0.0)
		var fire := GSWeaponCommand.new()
		fire.buttons = GSWeaponCommand.BUTTON_ATTACK
		fire.yaw = move.yaw
		fire.pitch = move.pitch
		killer.set_meta(&"bot_fire", fire)
		# The real shots may kill first: stop there, so the kill view's frames are not spent firing at a body.
		# A quarter magazine is kept, so the replayed eye is not reloading or dry-firing through the clip.
		for k in int(STRAFE_SEC / 0.1):
			await _wait(0.1)
			if not target.is_alive() or _low_magazine(killer):
				break
		if not target.is_alive() or _low_magazine(killer):
			break
	var fired: int = killer.weapons.fire_seq if killer.weapons != null else -1
	print("killer ", _held_id(killer), " fire_seq ", fired)


## True when [param who]'s held magazine is under a quarter full.
func _low_magazine(who: Object) -> bool:
	var slot: GSWeaponSlot = who.arsenal.current() if who.arsenal != null else null
	if slot == null or slot.def == null or not slot.def.uses_magazine():
		return false
	return slot.magazine * 4 < slot.def.magazine


## The id of the weapon [param who] holds, so the kill is reported with the gun the replay draws.
func _held_id(who: Object) -> StringName:
	var def = who.arsenal.current_def() if who.arsenal != null else null
	return def.id if def != null else &"smg"


func _lethal(game: Object, killer: Object, me: Object) -> GSDamage:
	_aim_at(killer, me)
	var damage := GSDamage.make(killer.player_id, me.player_id, 1000.0, game.combat.damage_type(FcContent.DAMAGE_BULLET))
	damage.weapon_id = _held_id(killer)
	damage.tick = game.current_tick()
	return damage


## The last kill is the local player's, with fire held: the final killcam must play its full time
## (the held button is no new press) and only then the winner reveal comes.
func _run_seq() -> void:
	var view = _client.get("killview")
	# The clip is cut post_seconds after the death, so the view starts a moment later, not at once.
	for i in 50:
		if view == null or view.is_active():
			break
		await _wait(0.1)
	var saved := 0
	for i in int(SEQ_FPS * SEQ_SEC):
		await _wait(1.0 / SEQ_FPS)
		if view == null or not view.is_active():
			break
		_shot("kill_%03d" % i)
		saved += 1
	print("kill view frames: ", saved)
	quit(0 if saved > 0 else 1)


func _run_final(game: Object, me: Object, bots: Dictionary) -> void:
	var victim: Object = await _with_clear_view(game, me, bots)
	Input.action_press(&"arena_fire")
	game.combat.apply_damage(_lethal(game, me, victim))
	print("final kill: victim alive=", victim.is_alive(), " state=", game.match_node.state)
	var kc = _client.get("killcam")
	var t := 0.0
	var started_at := -1.0
	var ended_at := -1.0
	var marks := {0.5: "final_0_5", 1.5: "final_1_5", 3.0: "final_3", 5.0: "final_5", 7.5: "final_7_5", 9.0: "final_9", 12.0: "final_12"}
	while t < 14.0:
		await _wait(0.1)
		t += 0.1
		if kc.is_playing() and started_at < 0.0:
			started_at = t
		if started_at >= 0.0 and ended_at < 0.0 and not kc.is_playing():
			ended_at = t
		for m: float in marks:
			if absf(t - m) < 0.05:
				_shot(marks[m])
				print("t=%.1f playing=%s" % [t, kc.is_playing()])
	Input.action_release(&"arena_fire")
	print("killcam started at %.1f, ended at %.1f (seconds after the kill)" % [started_at, ended_at])
	quit(0 if started_at >= 0.0 and ended_at - started_at > 5.0 else 1)

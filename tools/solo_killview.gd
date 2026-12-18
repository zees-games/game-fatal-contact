extends SceneTree

## The standalone flow: the real Fatal Contact scene offline, a bot kills the local player, frames saved at
## death + 1 s, +3 s (kill view) and at match end (final killcam). Run: tools/solo_killview.sh [outdir]
## Exit 1 when the kill view never started. `tools/solo_killview.sh <dir> seq` also saves the kill view as a clip's
## frames, kill_NNN.png at SEQ_FPS from the death on (for gs_game_visual_judge.sh, which judges clips, not stills).

const FcContent := preload("res://game/fc_content.gd")
const SEQ_FPS := 15.0
const SEQ_SEC := 6.0  # the cap; the clip ends with the kill view
const AFTER_SEC := 8.0  # the cap after the view: spectator cameras until the respawn
## How long the killer fires before the kill, and how long each strafe leg lasts.
const FIRE_SEC := 2.0
const LEAD_SEC := 2.0
const TURN_DEG_PER_STEP := 3.0
const STRAFE_SEC := 0.6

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
		await _run_seq(me)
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


## A bot 5-9 m from [param me] along an unobstructed line (the farthest such), so the replayed eye does not stare at a pillar and the body is near.
func _with_clear_view(game: Object, me: Object, bots: Dictionary) -> Object:
	var best: Object = null
	var best_d := -1.0
	var trace: Variant = game.combat.trace
	for id in bots:
		var b: Object = bots[id]
		var from: Vector3 = (b as Node3D).global_position + Vector3(0.0, 1.6, 0.0)
		var to: Vector3 = (me as Node3D).global_position + Vector3(0.0, 1.6, 0.0)
		var d := from.distance_to(to)
		if d > 9.0 or d < 5.0 or not (trace as GSTrace).line_of_sight(from, to) or not _open_ahead(trace as GSTrace, from, to):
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
	for d: float in [8.0, 7.0, 6.0, 9.0]:
		for k in 24:
			var spot := at + Vector3(0.0, 0.0, d).rotated(Vector3.UP, k * TAU / 24.0)
			if trace.line_of_sight(spot + eye, at + eye) and trace.line_of_sight(spot + eye, spot - Vector3(0.0, 1.0, 0.0)) == false and _open_ahead(trace, spot + eye, at + eye):
				bot.controller.teleport(spot)
				await _wait(2.0)
				return d
	print("no open spot with a clear line to the player")
	return -1.0


## True when a fan of rays within 30 degrees of the line to [param to] runs free for 6 m (and 4 m to each side, 6 m up), so the replayed eye looks across open ground, not along a wall.
func _open_ahead(trace: GSTrace, eye: Vector3, to: Vector3) -> bool:
	var ahead := to - eye
	ahead.y = 0.0
	ahead = ahead.normalized() * minf(6.0, ahead.length() - 1.5)
	for deg: float in [-30.0, -15.0, 0.0, 15.0, 30.0]:
		var q := PhysicsRayQueryParameters3D.create(eye, eye + ahead.rotated(Vector3.UP, deg_to_rad(deg)), 0xFFFFFFFF)
		if not root.world_3d.direct_space_state.intersect_ray(q).is_empty():
			return false
	# The strafe sweeps sideways, and an overhang above the eye fills the frame's top: both must be open too.
	var side := ahead.normalized() * 4.0
	for deg: float in [-90.0, 90.0]:
		var q := PhysicsRayQueryParameters3D.create(eye, eye + side.rotated(Vector3.UP, deg_to_rad(deg)), 0xFFFFFFFF)
		if not root.world_3d.direct_space_state.intersect_ray(q).is_empty():
			return false
	var up := PhysicsRayQueryParameters3D.create(eye, eye + Vector3(0.0, 6.0, 0.0), 0xFFFFFFFF)
	return root.world_3d.direct_space_state.intersect_ray(up).is_empty()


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


## Turns [param who] toward [param target] by at most [param max_deg], the way a player's mouse does: no whole-frame snap in the replayed eye.
func _track(who: Object, target: Object, max_deg: float) -> void:
	var d: Vector3 = (target as Node3D).global_position - (who as Node3D).global_position
	var want := rad_to_deg(atan2(-d.x, -d.z))
	var yaw: float = who.controller.state.yaw
	yaw += clampf(wrapf(want - yaw, -180.0, 180.0), -max_deg, max_deg)
	who.controller.state.yaw = yaw
	var hold: GSFpsCommand = who.get_meta(&"bot_move")
	hold.yaw = yaw
	if who.get(&"view_now") != null:
		who.set(&"view_now", Vector2(yaw, 0.0))


## The killer strafes, tracking the victim with a limited turn rate, for LEAD_SEC (the replay's whole lead window shows a
## moving eye), then holds the trigger for up to FIRE_SEC so the recording has real shots (fire count, recoil).
func _fire_at(killer: Object, target: Object, sec: float) -> void:
	var fire := GSWeaponCommand.new()
	fire.buttons = GSWeaponCommand.BUTTON_ATTACK
	var t := 0.0
	while t < LEAD_SEC + sec:
		var firing := t >= LEAD_SEC
		_track(killer, target, TURN_DEG_PER_STEP)
		var move: GSFpsCommand = killer.get_meta(&"bot_move")
		move.move = Vector2(1.0 if int(t / STRAFE_SEC) % 2 == 0 else -1.0, 0.0)
		if firing:
			fire.yaw = move.yaw
			fire.pitch = move.pitch
			killer.set_meta(&"bot_fire", fire)
		await _wait(0.05)
		t += 0.05
		# The real shots may kill first: stop there. A quarter magazine is kept, so the eye is not reloading.
		if firing and (not target.is_alive() or _low_magazine(killer)):
			break
	var still: GSFpsCommand = killer.get_meta(&"bot_move")
	still.move = Vector2.ZERO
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
func _run_seq(me: Object) -> void:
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
		_log_eye(i, view)
		saved += 1
	print("kill view frames: ", saved)
	# Then on to the respawn: the spectator's freeze and first-person cameras and the first alive frames
	# (footage 1217 #6: the camera inside the killer's body and gun after the view handed back).
	var after := 0
	var alive_frames := 0
	for i in int(SEQ_FPS * AFTER_SEC):
		await _wait(1.0 / SEQ_FPS)
		_shot("after_%03d" % i)
		_log_eye(1000 + i, view)
		after += 1
		if me.is_alive():
			alive_frames += 1
			if alive_frames >= 8:
				break
	print("after frames: ", after, " respawned alive=", me.is_alive())
	# And a map change with the player alive (footage 1217 #19: the own body rebuilt whole around the eye).
	var changing: Object = _client
	var done := [false]
	var go := func() -> void:
		var r: GSResult = await changing.call(&"change_from_menu", StringName("map:dm_pit"))
		print("map change ok=", r.ok)
		done[0] = true
	go.call()
	var change := 0
	for i in int(SEQ_FPS * 12.0):
		await _wait(1.0 / SEQ_FPS)
		if i % 2 == 0:
			_shot("change_%03d" % i)
			change += 1
		if done[0] and i > 30:
			break
	print("map change frames: ", change, " done=", done[0])
	quit(0 if saved > 0 and after > 0 and done[0] else 1)


## One line per saved frame: the viewport camera's place and aim and the replayed second, to find a snap or a freeze.
func _log_eye(i: int, view: Object) -> void:
	var cam := root.get_viewport().get_camera_3d()
	if cam == null:
		return
	var f := -cam.global_basis.z
	var t: float = view.kv.killcam.progress() if view.kv != null and view.kv.killcam != null else -1.0
	print("EYE %03d pos=(%.2f %.2f %.2f) fwd=(%.3f %.3f %.3f) fov=%.1f prog=%.3f" % [i, cam.global_position.x, cam.global_position.y, cam.global_position.z, f.x, f.y, f.z, cam.fov, t])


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

extends GSGameCheckSuite

const FcContent := preload("../game/fc_content.gd")
const KillPov := preload("../game/fc_kill_pov.gd")
const Bodies := preload("../game/fc_killcam_bodies.gd")
const KillcamShots := preload("../game/fc_killcam_shots.gd")
const KillPovView := preload("../game/fc_kill_pov_view.gd")
const Prewarm := preload("../game/fc_client_prewarm.gd")
const Passes := preload("headless_killcam_passes.gd")
const ReplayHands := preload("killcam_replay_hands.gd")
const Churn := preload("killcam_churn.gd")
const HitchCvars := preload("../game/fc_hitch_cvars.gd")
const ViewCvars := preload("../game/fc_view_cvars.gd")

const EXPECTED_CHECKS := 101
## Bones gs-player-char's floor lift writes after a replayed blend, and how far it may turn them off it.
const LIFTED_LEG_BONES := ["UpperLeg.L", "UpperLeg.R", "LowerLeg.L", "LowerLeg.R", "Foot.L", "Foot.R"]
const LIFTED_LEG_MAX_RAD := 0.1

## The standalone game, as a player lives it: a bot kills the local player (the kill view of the
## killer plays), then a bot's kill ends the match (the final killcam plays its time, a skip key
## pressed at once is ignored, and the podium waits for it).
var _client: Node = null


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _until(cond: Callable, limit: float) -> bool:
	var t := 0.0
	while t < limit:
		if cond.call():
			return true
		await _wait(0.05)
		t += 0.05
	return cond.call()


func _lethal(game: Object, killer: Object, me: Object) -> GSDamage:
	var damage := GSDamage.make(killer.player_id, me.player_id, 1000.0, game.combat.damage_type(FcContent.DAMAGE_BULLET))
	damage.weapon_id = &"smg"
	damage.tick = game.current_tick()
	return damage


func _press(action: StringName) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	return e


func _run() -> void:
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	var gm: Object = null
	while gm == null or gm.match_node == null:
		await _wait(0.1)
		gm = _client.get("game")
	_test_kill_mesh_ids()
	gm.match_node.rules.warmup_sec = 0.0
	gm.match_node.rules.countdown_sec = 0.0
	gm.match_node.rules.min_players = 1
	gm.match_node.rules.score_limit = 2
	var me: Object = null
	var live := false
	for i in 1200:
		await _wait(0.1)
		me = _client.get("player")
		if me != null and me.is_alive() and gm.match_node.state == GSMatch.State.LIVE:
			live = true
			break
	if not _check(live, "the offline match goes live"):
		_report(EXPECTED_CHECKS)
		return
	var bots: Dictionary = _client.get("_bots")
	for id in bots:
		bots[id].set_meta(&"bot_scripted", true)
		# The last move the AI wrote stays in force once it is skipped; a bot that walks on is a moving target.
		bots[id].set_meta(&"bot_move", GSFpsCommand.new())
		bots[id].set_meta(&"bot_fire", GSWeaponCommand.new())
	# Enemy bars are off by default (mp_enemy_bar_mode 0); this test is about the replay camera hiding them, so turn them on.
	gm.set_movement_rules({"enemy_bar_mode": 2.0})
	await _wait(4.0)
	var killer: Object = bots.values()[0]
	var hurt := GSDamage.make(me.player_id, killer.player_id, 5.0, gm.combat.damage_type(FcContent.DAMAGE_BULLET))
	hurt.weapon_id = &"smg"
	hurt.tick = gm.current_tick()
	gm.combat.apply_damage(hurt)
	await _wait(0.4)
	_check(_tags_visible(bots, me) > 0, "control: a hurt bot's health bar shows on the live camera")
	await _check_lens(gm, me, killer)
	for i in 60:
		gm.combat.apply_damage(_lethal(gm, killer, me))
		if not me.is_alive():
			break
		await _wait(1.0)
	_check(not me.is_alive(), "a bot kills the local player")
	await _test_kill_view(me, killer, bots)
	_check(await _until(func() -> bool: return me.is_alive(), 15.0), "then the player respawns")

	await _test_final_killcam(gm, me, killer, bots)
	await get_tree().process_frame
	_check(Passes.ghost_passes(get_tree().root).is_empty(), "after the deaths, kill views and final killcam no hidden view model still draws its gun", str(Passes.ghost_passes(get_tree().root)))
	_check(Passes.shown_guns(get_tree().root) <= 1, "and at most one first-person gun is shown", str(Passes.shown_guns(get_tree().root)))
	_report(EXPECTED_CHECKS)


## The killer's view after the local player's death: it draws at once, hides health bars and a shell ballot,
## runs its time, then hands the camera and the ballot back.
func _test_kill_view(me: Object, killer: Object, bots: Dictionary) -> void:
	# A stand-in for the client shell's map ballot (gs-ui GSBallotPanel joins gs_hud_cover): drawn over the game, not built by it.
	var ballot := Control.new()
	ballot.add_to_group(&"gs_hud_cover")
	get_tree().root.add_child(ballot)
	var kv: Node = _client.get("killview")
	_check(kv != null and await _until(func() -> bool: return kv.is_active(), 3.0),
		"the killer's view plays after the death, offline")
	var t0 := Time.get_ticks_msec()
	# The clip is complete when it arrives: the first replay frame is drawn at once, never after a wait
	# that leaves the live death scene under the banner.
	await _wait(0.15)
	_check(kv.kv.killcam.state == GSKillcam.State.PLAYING, "the replay is drawing within 0.2 s of the death view starting, not waiting under the banner")
	_check(kv.camera.current, "the replay camera is the current one by then")
	await _wait(1.05)
	_check(KillPov.is_replay_camera(kv.camera), "the kill view's camera is flagged as a replay")
	_check(_tags_visible(bots, me) == 0, "no health bar shows over anybody during the kill view")
	await ReplayHands.check_own_gun_off(self, kv)
	var hud: Object = _client.get("hud")
	_check(hud != null and String(hud.get(&"roam_hint")) == "", "no spectate key prompt (Free camera) over the killer's screen (owner 2026-12-17)",
		str(hud.get(&"roam_hint")) if hud != null else "no hud")
	_check(ballot.modulate.a == 0.0, "a shell ballot is not drawn over the kill view (owner's match: the vote sat on the killer's view)", str(ballot.modulate.a))
	ballot.visible = false
	ballot.visible = true
	await get_tree().process_frame
	_check(ballot.modulate.a == 0.0 and ballot.visible, "and stays hidden when the vote updates and shows itself again, without taking its visibility", str(ballot.modulate.a))
	await _check_killer_screen(kv, killer)
	_check(kv.is_active(), "and is still playing a second on")
	await _until(func() -> bool: return not kv.is_active(), 10.0)
	_check(float(Time.get_ticks_msec() - t0) > 1500.0, "it ran its time, not skipped at once")
	var screen: Node = _client.get_node_or_null("KillViewScreen")
	_check(screen != null and screen.hands == null, "the killer's viewmodel is gone when the replay ends")
	_check(not KillPov.is_replay_camera(kv.camera), "and the camera is no longer flagged")
	# process_frame fires before that frame's _process: the kill view may end after the presentation ran in its frame, so
	# the restore lands one frame later. Two signals put one whole frame of _process between the end and the check.
	await get_tree().process_frame
	await get_tree().process_frame
	_check(ballot.modulate.a == 1.0 and ballot.visible, "the ballot is drawn again once the replay ends", str(ballot.modulate.a))
	ballot.queue_free()
	await _check_recoil(screen, killer)


## The match-ending kill starts a final killcam that shows the real last kill.
## killview_equip (261 ms in the owner's match): with deferred views the cover held only the carried and default guns
## on the kill view, so a killer's other gun was equipped cold on the kill screen. Under the cover it now holds all.
func _test_kill_mesh_ids() -> void:
	var table: Array = AwWeaponArtTable.table().keys()
	var cover: Array = []
	for id: Variant in table.slice(0, 2):
		cover.append(AwWeaponArtTable.table()[id])
	_check(HitchCvars.VARS.has(&"cl_killview_warm_all") and HitchCvars.killview_warm_all, "cl_killview_warm_all is a hitch cvar, on by default")
	_check(is_equal_approx(AwViewOverlay.release_idle_sec, ViewCvars.DEFAULT_IDLE_SEC) and ViewCvars.DEFAULT_IDLE_SEC < 4.0, "cl_view_overlay_idle_sec holds idle overlay ports shorter than the addon's 4 s", str(AwViewOverlay.release_idle_sec))
	var all: Array = Prewarm.kill_mesh_ids(cover, false, true)
	_check(table.size() > 2 and all.size() == table.size(), "with late views the cover holds every weapon on the kill view", "%d of %d" % [all.size(), table.size()])
	_check(Prewarm.kill_mesh_ids(cover, false, false) == table.slice(0, 2), "cl_killview_warm_all 0 holds only the cover's guns")
	var late: Array = []
	for id: Variant in table:
		late.append(AwWeaponArtTable.table()[id])
	_check(Prewarm.late_kill_ids(late, all).is_empty() and Prewarm.late_kill_ids(late, table.slice(0, 2)).size() == table.size() - 2,
		"the late views hold on the kill view only what the cover did not")


func _test_final_killcam(gm: Object, me: Object, killer: Object, bots: Dictionary) -> void:
	var host: Node = _client.get("killcam")
	_check(host != null, "the client has a final killcam")
	await _wait(1.0)
	for i in 30:
		gm.combat.apply_damage(_lethal(gm, killer, me))
		if not me.is_alive():
			break
		await _wait(0.5)
	_check(await _until(func() -> bool: return host.is_playing(), 8.0), "the match-ending kill starts the final killcam")
	var data: Dictionary = host.killcam.kill().get("data", {})
	_check(int(data.get("killer", 0)) == killer.player_id and int(data.get("victim", 0)) == me.player_id,
		"it shows the real last kill", str(data))
	host.killcam._unhandled_input(_press(&"arena_fire"))
	_check(host.is_playing(), "a fire press in its first second does not skip it")
	var shown := Time.get_ticks_msec()
	await _wait(1.5)
	_check(_tags_visible(bots, me) == 0, "no health bar shows over anybody during the final killcam")
	var read: int = host.get(&"poses_read")
	var kept: int = host.get(&"poses_kept")
	_check((host.get(&"pose_unchanged_fn") as Callable).is_valid() and read > 0,
		"poses are recorded through the cl_killcam_pose_lod hook (%d read, %d kept from the last read)" % [read, kept])
	Bodies.pose_lod = false
	var off := not Bodies.pose_unchanged(killer)
	Bodies.pose_lod = true
	_check(off, "cl_killcam_pose_lod 0 reads every body at every pose")
	await _check_poses(host, killer, me)
	await _check_events(killer, me)
	var reveal: Node = _client.get("winner_reveal")
	_check(host.is_playing() and (reveal == null or not reveal.is_active()), "after 1.5 s it plays on and the podium waits")
	await _until(func() -> bool: return not host.is_playing(), 12.0)
	_check(float(Time.get_ticks_msec() - shown) > 2000.0, "it played several seconds before the summary")


## The kill view is the killer's own screen: camera at their eye, their viewmodel, a crosshair.
func _check_killer_screen(kv: Node, killer: Object) -> void:
	var screen: Node = _client.get_node_or_null("KillViewScreen")
	_check(screen != null and screen.hands != null and screen.hands.is_visible_in_tree(), "the replay shows the killer's viewmodel")
	_check(screen != null and screen.hands != null and screen.hands.get_parent() == kv.camera, "the viewmodel rides the replay camera")
	var held: StringName = killer.arsenal.current().def.id if killer.arsenal.current() != null else &""
	_check(screen != null and screen.hands != null and screen.hands.equipped() == held, "it holds the weapon the killer held", str(held))
	_check(screen != null and screen.hands != null and screen.hands.find_child("Arms", true, false) == null and screen.arms != null and screen.arms.get_parent() == kv.camera, "the view model's own sleeve is off and the shared arms ride the camera instead")
	_check(screen != null and screen.crosshair != null and screen.crosshair.is_visible_in_tree() and not kv.crosshair.visible, "the killer's crosshair is drawn, the plain one is not")
	var eye: Vector3 = killer.controller.motor.eye_position(killer.controller.state)
	_check(kv.camera.global_position.distance_to(eye) < 0.6, "the camera is at the killer's eye", "%.2f m: camera %s, eye %s" % [kv.camera.global_position.distance_to(eye), kv.camera.global_position, eye])


## A replayed shot kicks the replay camera through the view model's own recoil, and flashes the muzzle.
func _check_recoil(screen: Node, killer: Object) -> void:
	var cam := Camera3D.new()
	add_child(cam)
	var base := Transform3D(Basis.IDENTITY, Vector3(0.0, 50.0, 0.0))
	var aux := KillPov.aux_of(killer)
	_check(aux.size() == GSKillViewRing.AUX and KillPov.SIZE == GSKillViewRing.AUX, "the aux layout is the twelve floats the ring records")
	_check(KillPov.aux_of(killer, 8).size() == 8 and KillPov.aux_of(null, 20).size() == 20, "a ring of another size gets that many slots, never an out-of-range write")
	var floor_json: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://requires.floor.json"))
	_check(int(floor_json["addons"]["gs_replay"]) >= 9, "the pack requires the gs-replay that records twelve aux floats and the event hook")
	aux[KillPov.KICK_PITCH] = 2.0
	aux[KillPov.FLAGS] = KillPov.GROUNDED
	var climb := 0.0
	var flashed := 0
	for i in 40:
		aux[2] = 1.0 if i < 10 else 2.0
		cam.global_transform = base
		screen.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
		climb = maxf(climb, rad_to_deg(asin(clampf(-cam.global_basis.z.y, -1.0, 1.0))))
		if screen.flashes != null:
			flashed = maxi(flashed, screen.flashes.live_count())
		await get_tree().process_frame
	_check(climb > 0.3, "a replayed shot kicks the killer's camera up (%.2f degrees)" % climb)
	_check(flashed > 0, "and flashes the muzzle", str(flashed))
	screen.present({})
	cam.queue_free()


## Every other body in the final killcam wears the pose it was drawn in at the replayed moment, not its rest pose.
func _check_poses(host: Node, killer: Object, me: Object) -> void:
	# The bones are read inside the replay's frame_drawn, right after the host posed them: what that frame draws. Read at
	# the next frame's process_frame they had been through that frame's physics ticks (0-N of them, by wall time), which
	# is not what was drawn. (frame_pre_draw is not emitted headless.)
	var at := [NAN, -1]
	var mark := func(s: Dictionary) -> void:
		at[0] = s["time"]
		at[1] = Engine.get_process_frames()
	# gs-replay 12: the compared bodies are posed although the replay camera is not looking at them (cull_unseen).
	var kept: Variant = host.get(&"always_posed")
	if kept != null:
		var every := {}
		for p: Object in _client.get("game").call(&"players"):
			every[p.get(&"player_id")] = true
		host.set(&"always_posed", every)
	host.killcam.frame_drawn.connect(mark)
	# Two frames: the replay's first pose culls nothing (the camera is still the game's), the second is the one compared.
	await host.killcam.frame_drawn
	await host.killcam.frame_drawn
	host.killcam.frame_drawn.disconnect(mark)
	if kept != null:
		host.set(&"always_posed", kept)
	var drawn: Dictionary = host.poses.sample(at[0]) if at[1] == Engine.get_process_frames() else {}
	var compared := 0
	var worst := 0.0
	var worst_leg := 0.0
	var off_rest := INF
	for id: Variant in (drawn.get("b", {}) as Dictionary):
		var p: Object = _client.get("game").call(&"player_for", id)
		if p == null or p == killer or p == me or not (drawn["a"] as Dictionary).has(id):
			continue
		var a: PackedFloat32Array = drawn["a"][id]
		var b: PackedFloat32Array = drawn["b"][id]
		var sk: Skeleton3D = p.figure.skeleton()
		for i in sk.get_bone_count():
			var k := 13 + i * 4
			var want := Quaternion(a[k], a[k + 1], a[k + 2], a[k + 3]).normalized().slerp(Quaternion(b[k], b[k + 1], b[k + 2], b[k + 3]).normalized(), drawn["alpha"])
			var off := sk.get_bone_pose_rotation(i).normalized().angle_to(want)
			# gs-player-char's pose_apply lifts a foot the blend between two rows carried under the floor (two-bone, visual
			# only, aa9b263): the leg bones are drawn off the blend on purpose (fc_swat 0.027 rad), bounded, not compared exact.
			if LIFTED_LEG_BONES.has(sk.get_bone_name(i)):
				worst_leg = maxf(worst_leg, off)
			else:
				worst = maxf(worst, off)
		var rest := 0.0
		for i in sk.get_bone_count():
			rest = maxf(rest, sk.get_bone_pose_rotation(i).normalized().angle_to(sk.get_bone_rest(i).basis.get_rotation_quaternion()))
		off_rest = minf(off_rest, rest)
		compared += 1
	_check(compared > 0 and worst < 0.02, "the final killcam draws each body in its recorded pose (%d bodies, worst %.3f rad)" % [compared, worst])
	_check(compared > 0 and worst_leg < LIFTED_LEG_MAX_RAD, "and its legs within the floor lift of it (worst %.3f rad, limit %.2f)" % [worst_leg, LIFTED_LEG_MAX_RAD])
	_check(compared > 0 and off_rest > 0.3, "and none stands in its rest pose (least %.2f rad from it)" % off_rest)


## Another player's shot and death are replayed: a mirrored (remote) body records its fire count, a new count flashes
## its muzzle once, and the victim's row turning dead drops a ragdoll that the restore takes away again.
func _check_events(killer: Object, me: Object) -> void:
	var bot: Object = null
	for p: Object in _client.get("game").call(&"players"):
		if p != killer and p != me and p.get(&"body_mesh") != null and p.get(&"held") != null:
			bot = p
			break
	_check(bot != null, "a bot with a body and a held gun is there to replay")
	if bot == null:
		_check(false, "skipped: no bot", "a")
		_check(false, "skipped: no bot", "b")
		_check(false, "skipped: no bot", "c")
		_check(false, "skipped: no bot", "d")
		return
	var was: Array = [bot.mirrored, bot.mirror_fire_seq, bot.mirror_fire_kind]
	bot.mirrored = true
	bot.mirror_fire_seq = 7
	bot.mirror_fire_kind = AwWeaponNet.KIND_SHOT
	var aux := KillPov.aux_of(bot)
	bot.mirrored = was[0]
	bot.mirror_fire_seq = was[1]
	bot.mirror_fire_kind = was[2]
	_check(aux[2] == 7.0 and aux[3] == float(AwWeaponNet.KIND_SHOT), "a remote body records its fire count and kind", str(aux))
	var row := func(seq: float, alive: bool) -> Array:
		return [Vector3.ZERO, 0.0, 0.0, alive, 1.6] + [0.0, 0.0, seq, float(AwWeaponNet.KIND_SHOT)]
	var flashes := func() -> int:
		var n := 0
		for f: Node in get_tree().root.find_children("*", "AwShotFx", true, false):
			n += (f as AwShotFx).live_count()
		return n
	var yard: GSPlayerRagdolls = _client.get("ragdolls")
	var body: Node3D = bot.body_mesh
	var shown := body.visible
	body.visible = true
	Bodies.replay_events(bot, row.call(3.0, true), row.call(3.0, true), 0.0, false, yard)
	var before: int = flashes.call()
	Bodies.replay_events(bot, row.call(3.0, true), row.call(4.0, true), 1.0, false, yard)
	var after: int = flashes.call()
	_check(after > before, "a new fire count in the replay flashes the muzzle", "%d -> %d" % [before, after])
	Bodies.replay_events(bot, row.call(4.0, true), row.call(4.0, true), 0.0, false, yard)
	_check(flashes.call() == after, "the same count does not flash twice")
	var live := yard.live().size() if yard != null else 0
	# A replay names its victim in every call, so the alive flag is tracked from the first.
	Bodies.replay_events(bot, row.call(4.0, true), row.call(4.0, true), 0.0, true, yard)
	Bodies.replay_events(bot, row.call(4.0, true), row.call(4.0, false), 1.0, true, yard)
	_check(yard != null and yard.live().size() == live + 1 and bot.has_meta(Bodies.FALL_META), "the victim's row turning dead drops a ragdoll")
	await _check_shots(bot, row, yard)
	Bodies.restore_body(bot, [body.transform, shown])
	await get_tree().process_frame
	_check(not bot.has_meta(Bodies.FALL_META), "and the restore takes it away")


## A shot is recorded when a body's fire count moves, kept within a cap, and the replay draws that recorded shot
## (flash and tracer) once, from where the gun stood.
func _check_shots(bot: Object, row: Callable, yard: GSPlayerRagdolls) -> void:
	_check(_client.get("killcam_shots") != null, "the client records killcam shots beside the bodies")
	var shots := KillcamShots.new()
	shots.parent = _client
	shots.state_fn = Bodies.state_of
	var was: Array = [bot.mirrored, bot.mirror_fire_seq, bot.mirror_fire_kind]
	bot.mirrored = true
	bot.mirror_fire_kind = AwWeaponNet.KIND_SHOT
	bot.mirror_fire_seq = 30
	shots.record(10.0, [bot])
	_check(shots.shots.is_empty(), "a body that has not fired since recording began records no shot")
	bot.mirror_fire_seq = 31
	shots.record(10.5, [bot])
	_check(shots.shots.size() == 1 and (shots.shots[0]["dir"] as Vector3).is_normalized(), "a moved fire count records one shot with its muzzle and aim")
	var shown: bool = bot.body_mesh.visible
	bot.body_mesh.visible = true
	Bodies.replay_events(bot, row.call(30.0, true), row.call(30.0, true), 0.0, false, yard, shots, 10.4)
	Bodies.replay_events(bot, row.call(30.0, true), row.call(31.0, true), 1.0, false, yard, shots, 10.5)
	var drawn: int = shots.fx.live_count() if shots.fx != null else 0
	var tracers: int = shots.fx.tracer_count() if shots.fx != null else 0
	_check(drawn > 0 and tracers > 0, "the replay draws the recorded shot's flash and tracer", "%d fx, %d tracers" % [drawn, tracers])
	_check(shots.take(int(bot.player_id), 10.5).is_empty(), "and each recorded shot is replayed once")
	for i in 400:
		bot.mirror_fire_seq = 100 + i
		shots.record(11.0 + i * 0.001, [bot])
	_check(shots.shots.size() <= KillcamShots.MAX_SHOTS, "recorded shots are capped", str(shots.shots.size()))
	bot.body_mesh.visible = shown
	bot.mirrored = was[0]
	bot.mirror_fire_seq = was[1]
	bot.mirror_fire_kind = was[2]
	if shots.fx != null:
		shots.fx.queue_free()


## Health bars that draw on this frame over the bots and the local player.
func _tags_visible(bots: Dictionary, me: Object) -> int:
	var n := 0
	var all: Array = bots.values()
	all.append(me)
	for p: Node in all:
		var tag := p.get_node_or_null("HealthTag") as Node3D
		if tag != null and tag.is_visible_in_tree():
			n += 1
	return n


## The replay lens stays out of solids for eyes recorded at, beside and inside walls, and the killer's gun
## meets the same wall response from a replayed eye as from a live one.
func _check_lens(gm: Object, me: Object, killer: Object) -> void:
	var layers: Array[StringName] = [&"world", &"prop"]
	var mask: int = gm.player_stack.physics.layout.mask_of(layers)
	var space: PhysicsDirectSpaceState3D = me.get_world_3d().direct_space_state
	var origin: Vector3 = me.global_position + Vector3.UP * 1.2
	var swept := 0
	var inside := 0
	var sunk := 0
	var sunk_inside := 0
	var wall_eye := Vector3.ZERO
	var wall_dir := Vector3.ZERO
	for i in 24:
		var dir := Vector3.FORWARD.rotated(Vector3.UP, TAU * i / 24.0)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + dir * 12.0, mask))
		if hit.is_empty():
			continue
		for d in [0.0, 0.03, 0.08, 0.2]:
			var eye: Vector3 = (hit["position"] as Vector3) - dir * d
			var placed := KillPov.clear_eye(space, eye, dir, mask)
			swept += 1
			if GSCameraProbe.is_inside(space, placed, 0.05, mask):
				inside += 1
		# Sunk in the wall and looking along it (a recording that cut the corner): sideways and deeper than the sweep.
		var along := dir.rotated(Vector3.UP, PI * 0.5)
		for d in [0.05, 0.3, 0.8]:
			var eye: Vector3 = (hit["position"] as Vector3) + dir * d
			if not GSCameraProbe.is_inside(space, eye, 0.05, mask):
				continue
			var placed := KillPov.clear_eye(space, eye, along, mask)
			sunk += 1
			if GSCameraProbe.is_inside(space, placed, 0.05, mask) or placed.distance_to(eye) > KillPov.CLEAR_STEP_OUT + 0.01:
				sunk_inside += 1
		if wall_dir == Vector3.ZERO:
			wall_eye = (hit["position"] as Vector3) - dir * 0.3
			wall_dir = dir
	_check(swept >= 20, "the sweep found walls to test the lens against", str(swept))
	_check(inside == 0, "no replay lens ends inside a solid, over eyes at, beside and in walls", "%d of %d" % [inside, swept])
	_check(sunk >= 10 and sunk_inside == 0, "an eye sunk in a wall, looking along it, steps out to the nearest clear spot", "%d of %d" % [sunk_inside, sunk])
	var cam := Camera3D.new()
	add_child(cam)
	cam.look_at_from_position(wall_eye, wall_eye + wall_dir)
	var view := KillPovView.new()
	view.world_mask = mask
	view.feel_rules = gm.get(&"feel_rules") as AwViewFeel
	view.ads_rules = gm.get(&"ads_rules") as AwAdsRules
	add_child(view)
	var aux := KillPov.aux_of(killer)
	var peak := 0.0
	for i in 40:
		cam.look_at_from_position(wall_eye, wall_eye + wall_dir)
		view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
		await get_tree().physics_frame
		if view.hands != null:
			peak = maxf(peak, view.hands.wall_amount())
	_check(view.hands != null and KillPov.is_replay_camera(cam), "the stand-in replay shows the killer's gun and is flagged")
	_check(peak > 0.0, "the replayed gun pulls back from a wall just ahead of the replayed eye", str(peak))
	var free := cam.global_position - wall_dir * 2.0
	var after := 0.0
	for i in 60:
		cam.look_at_from_position(free, free + wall_dir)
		view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
		await get_tree().physics_frame
		after = view.hands.wall_amount()
	_check(after < peak * 0.5, "and lowers it again in the open", "%s of %s" % [after, peak])
	view.present({})
	_check(not KillPov.is_replay_camera(cam), "ending the replay unflags the camera")
	await _check_rig_pool(view, cam, aux)
	await _check_parked_port(view, cam, aux)
	_check_stand_in_rig(view, cam, aux)
	_check_held_park(view)
	_check_arms_pool(view, cam, aux)
	# Looking away from the wall: 2 m off it a long gun was still pulled back by it, off the frame (a wall pose, not the hold).
	await ReplayHands.check(self, view, cam, aux, wall_eye - wall_dir * 2.0, -wall_dir)
	await _check_ghost_guns(view, cam, aux, wall_eye, wall_dir)
	await _check_behind_clear(view, cam, aux, wall_eye, wall_dir, mask)
	await Churn.check(self, view, cam, aux)
	cam.queue_free()
	view.queue_free()


func _check_rig_pool(view: KillPovView, cam: Camera3D, aux: PackedFloat32Array) -> void:
	# The rig pool: a kill view builds nothing it has built before.
	var used: Array = view.parked()
	var held := KillPov.weapon_of(aux[0])
	_check(view.hands == null and held != &"" and used.has(held), "the ended replay parks its view model, weapon in hand", str(used))
	var ids: Array = AwWeaponArtTable.table().keys()
	var _made: Array = view.warm(ids)
	_check(view.parked().size() == mini(KillPovView.rig_cap(), ids.size()), "warming parks a view model per weapon up to the pool's size", str(view.parked()))
	var children := view.get_child_count()
	_check(view.warm_meshes(ids, 0, 0) == 1, "holding every weapon once goes a slice at a time")
	var at := 1
	while at < ids.size():
		at = view.warm_meshes(ids, at, Time.get_ticks_msec() + 50)
	await get_tree().process_frame
	_check(view.get_child_count() == children and view.parked().size() == mini(KillPovView.rig_cap(), ids.size()), "and leaves no view model behind", "%d of %d" % [view.get_child_count(), children])
	var parked_rig: Variant = null
	for child in view.get_children():
		if child is AwViewModel and (child as AwViewModel).equipped() == held:
			parked_rig = child
	view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
	_check(view.hands != null and view.hands == parked_rig, "the next kill by that weapon takes the parked view model")
	var other: StringName = &""
	for id: Variant in view.parked():
		if id != held and id != &"":
			other = id
	var swapped: bool = other != &"" and view._swap_rig(other)
	_check(swapped and view.hands.equipped() == other and view.hands.get_parent() == cam and view.parked().has(held),
		"a gun change mid-replay swaps to the parked view model holding it (cl_killview_cache)", "%s %s" % [other, view.parked()])
	view.present({})


## fc-memory-growth-1: a rig parked after its wall-free pass ran kept a screen-size render target for the rest of the match.
func _check_parked_port(view: KillPovView, cam: Camera3D, aux: PackedFloat32Array) -> void:
	view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
	var rig: AwViewModel = view.hands
	if rig == null or rig._overlay == null:
		_check(false, "the kill view's gun has a wall-free pass for the parked port check")
		view.present({})
		return
	var was_current := cam.current
	cam.current = true
	rig._overlay.update(true, cam)
	var port: SubViewport = rig._overlay._viewport
	var full := port.size
	# A hitch in the frame that parks it: the next delta counts this time too, so a timer on deltas rings before the wall clock is there.
	OS.delay_msec(700)
	view.present({})
	var kept := port.size
	await get_tree().process_frame
	await get_tree().process_frame
	var held_mb := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	var give_up := Time.get_ticks_msec() + int((AwViewOverlay.release_idle_sec + 5.0) * 1000.0)
	while port.size.x > 2 and Time.get_ticks_msec() < give_up:
		await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	# 0 headless; on a GPU box this is what the parked port cost.
	print("parked port: texture memory %.0f MB at park, %.0f MB after the idle time (%s)" % [held_mb, Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, full])
	cam.current = was_current
	_check(full.x > 2 and kept == full and port.size.x <= 2, "a parked view model's wall-free pass gives its render target back after the idle time",
		"full %s, at park %s, after %s" % [full, kept, port.size])


## footage-1217 #16/#17: a rig parked while a late addon group streamed holds the table's base-rifle stand-in under the
## right id (a bolt sniper for a Carbine kill, or for the first frame of a Machine Pistol one). The art table rebuilt
## since: the kill view must draw the current row, from its first frame and on a mid-replay swap.
func _check_stand_in_rig(view: KillPovView, cam: Camera3D, aux: PackedFloat32Array) -> void:
	var id := KillPov.weapon_of(aux[0])
	var row: Variant = AwWeaponArtTable.table().get(id)
	var stale: AwViewModel = null
	for child in view.get_children():
		if child is AwViewModel and (child as AwViewModel).equipped() == id:
			stale = child
	if stale == null or not (row is AwWeaponVisual):
		_check(false, "a parked rig holds the replayed gun for the stand-in check", str(view.parked()))
		return
	# The row it was equipped from, before the rebuild: another object of the same id.
	stale._source_art = (row as AwWeaponVisual).duplicate() as AwWeaponVisual
	view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
	var first_ok: bool = view.hands != null and view.hands._source_art == row and view.hands.equipped() == id
	var other: StringName = &""
	for o: Variant in view.parked():
		if o != id and o != &"":
			other = o
	var swap_ok := true
	if other != &"":
		for child in view.get_children():
			if child is AwViewModel and (child as AwViewModel).equipped() == other:
				(child as AwViewModel)._source_art = (AwWeaponArtTable.table()[other] as AwWeaponVisual).duplicate() as AwWeaponVisual
		var changed := aux.duplicate()
		changed[0] = float(String(other).hash() & 0xFFFFFF)
		view.present({"camera": cam, "aux": changed, "fov": 75.0, "behind": false})
		swap_ok = view.hands._source_art == AwWeaponArtTable.table()[other] and view.hands.equipped() == other
	view.present({})
	_check(first_ok and swap_ok, "a kill view never draws a parked rig's stand-in from before the art table's rebuild (first frame and swap)",
		"first=%s swap=%s other=%s" % [first_ok, swap_ok, other])


## cl_killview_cache: the load parks the starting and scoped guns only (every gun in the table was +247 MB RSS and 1.2 s
## of load on dm_pit); the others are parked as players carry them, the oldest gun nobody holds making room.
func _check_held_park(view: KillPovView) -> void:
	var ids: Array = AwWeaponArtTable.table().keys()
	if ids.size() <= KillPovView.rig_cap():
		print("SKIP held park: the art table fits the pool")
		return
	var _made: Array = view.warm(ids)
	var parked: Array = view.parked()
	var fresh: StringName = &""
	for id: Variant in ids:
		if not parked.has(id):
			fresh = id
			break
	var all_held: Array[StringName] = [fresh]
	for id: Variant in parked:
		all_held.append(id)
	_check(parked.size() == KillPovView.rig_cap() and view.park_held(all_held) and view.parked() == parked,
		"a full pool whose every gun is in a hand builds nothing for another", "%s %s" % [fresh, view.parked()])
	var only: Array[StringName] = [fresh]
	var built := not view.park_held(only)
	var now: Array = view.parked()
	_check(built and now.has(fresh) and not now.has(parked[0]) and now.size() == parked.size(),
		"a gun in a hand the pool lacks takes the oldest parked gun nobody holds", "%s %s" % [parked, now])
	_check(view.park_held(only) and view.parked() == now, "and once parked builds nothing more", str(view.parked()))


## Owner's web profile: each kill view built the killer's arms (25-33 ms), and 0.5 s on a stock spare it then threw
## away (25-27 ms more). Arm rigs park per killer: a repeat killer builds nothing, and no spare is built while arms show.
func _check_arms_pool(view: KillPovView, cam: Camera3D, aux: PackedFloat32Array) -> void:
	var was: Callable = view.killer_look_fn
	# Lambdas capture by value: the killer is swapped inside a shared array.
	var killer: Array = [["arena-player-00000001", GSHumanoidLook.stock(1)]]
	view.killer_look_fn = func() -> Array: return killer[0]
	view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
	if view.arms == null:
		view.present({})
		view.killer_look_fn = was
		print("SKIP arms pool: this build draws the view model's own sleeves")
		return
	var first: Node = view.arms
	var before: Array = view.parked_arms()
	view.prepare_spare()
	_check(view.parked_arms() == before, "no spare arms are built while a kill view shows its own", "%s then %s" % [before, view.parked_arms()])
	view.present({})
	_check(view.parked_arms().has(killer[0][0]), "the ended kill view parks its arms under the killer", str(view.parked_arms()))
	killer[0] = ["arena-player-00000002", GSHumanoidLook.stock(2)]
	view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
	_check(view.arms != null and view.arms != first, "another killer gets another rig", str(view.parked_arms()))
	view.present({})
	killer[0] = ["arena-player-00000001", GSHumanoidLook.stock(1)]
	view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
	_check(view.arms == first, "a repeat killer takes the rig parked with their look", str(view.parked_arms()))
	view.present({})
	for i in KillPovView.RIGS + 2:
		killer[0] = ["arena-player-%08d" % (10 + i), GSHumanoidLook.stock(1)]
		view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
		view.present({})
	_check(view.parked_arms().size() == KillPovView.RIGS, "past the pool's size the oldest arms go", str(view.parked_arms()))
	_check_killer_team_arms(view, cam, aux, killer)
	view.killer_look_fn = was
	_check_killer_arms_warm(view)
	_check_prepare_staged(view)
	_check_unknown_weapon(view, cam, aux)


## Owner footage (fc-footage, theme D): a team killer's arms in the kill view were not the arms they had held. The live view draws a worn team body's
## arms and hands only (FcViewArms.team_look, `not_arm`); the kill view drew the whole body's mesh. A killer whose key names a worn body gets the live
## view's arms-only dress, on a parked rig rebuilt for them and on a new one; a killer in their own look keeps the whole mesh, also on that same rig.
func _check_killer_team_arms(view: KillPovView, cam: Camera3D, aux: PackedFloat32Array, killer: Array) -> void:
	killer[0] = ["arena-player-00000041|fc_swat|ffa", GSHumanoidLook.stock(3)]
	view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
	var worn: GSPlayerViewArms = view.arms
	if worn == null or not (&"hide_vertex_fn" in worn) or not worn.has_method(&"not_arm"):
		view.present({})
		print("SKIP killer team arms: this gs-player-char has no arms-only dress")
		return
	var fn: Callable = worn.hide_vertex_fn
	_check(fn.is_valid() and bool(fn.call(&"Spine2", Vector3.ZERO)) and not bool(fn.call(&"LowerArm.L", Vector3.ZERO)), "a team killer's kill-view arms hide all but the arms, as the live view's do", str(fn))
	view.present({})
	killer[0] = ["arena-player-00000042", GSHumanoidLook.stock(3)]
	for i in KillPovView.RIGS:  # each new key rebuilds the oldest parked rig, so the team killer's comes round again
		view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
		if view.arms == worn:
			break
		view.present({})
		killer[0] = ["arena-player-%08d" % (43 + i), GSHumanoidLook.stock(3)]
	_check(view.arms == worn and not view.arms.hide_vertex_fn.is_valid(), "the same rig rebuilt for a killer in their own look draws the whole mesh again", "%s %s" % [view.arms == worn, view.arms.hide_vertex_fn])
	view.present({})
	var made: GSPlayerViewArms = view._new_arms(GSHumanoidLook.stock(3), view._worn("arena-player-00000044|fc_swat|ffa"))
	_check(made.hide_vertex_fn.is_valid() and not view._worn("arena-player-00000044"), "a newly built team killer's rig is dressed arms-only too", str(made.hide_vertex_fn))
	made.free()


class _WarmPerson:
	extends RefCounted
	var player_id := 0
	var avatar: GSAvatar = null
	var team := -1


class _WarmGame:
	extends RefCounted
	var people: Array = []
	func players() -> Array:
		return people
	func player_for(id: int) -> Variant:
		for person: Variant in people:
			if int((person as Object).get(&"player_id")) == id:
				return person
		return null


## In the owner's web profile the first death by each bot built its arm rig in the kill's frame (146-149 ms). The
## warm-up builds one rig per player ahead, a call each, and stops when every look is parked.
func _check_killer_arms_warm(view: KillPovView) -> void:
	var was_rules: Object = view.rules
	var game := _WarmGame.new()
	for id in [31, 32]:
		var person := _WarmPerson.new()
		person.player_id = id
		game.people.append(person)
	view.rules = game
	view._exit_tree()  # the pool is full of earlier killers; empty it so the warm-up has room
	var turns := 0
	while not view.warm_killers():
		turns += 1
	var staged := GSPlayerViewArms.new()
	var steps := staged.has_method(&"build_step")
	staged.free()
	_check(not view.arms_building() and turns >= (6 if steps else 2), "each rig builds in stages across warm turns when gs-player-char can", str(turns))
	var keys: Array = view.parked_arms()
	_check(keys.has(KillPovView.look_for(game, 31)[0]) and keys.has(KillPovView.look_for(game, 32)[0]), "warming builds an arm rig for each player's look", str(keys))
	var before := keys.duplicate()
	_check(view.warm_killers() and view.parked_arms() == before, "and builds nothing once every look is parked", str(view.parked_arms()))
	view.rules = was_rules


## Owner win-native profiles: every kill view hitched 230-310 ms building the killer's rig whole in one frame. prepare_killer_arms
## (called 0.25 s after the death) must only begin a staged build, finished a stage a frame by _process.
func _check_prepare_staged(view: KillPovView) -> void:
	var was_rules: Object = view.rules
	var game := _WarmGame.new()
	var person := _WarmPerson.new()
	person.player_id = 51
	game.people.append(person)
	view.rules = game
	view._exit_tree()
	view.prepare_killer_arms(51)
	var key: String = KillPovView.look_for(game, 51)[0]
	var began: bool = view.arms_building() and not view.parked_arms().has(key)
	var frames := 0
	while view.arms_building() and frames < 200:
		view._process(0.016)
		frames += 1
	_check(began and frames >= 2 and view.parked_arms().has(key), "prepare_killer_arms builds the killer's rig in stages, not whole in the death frame", "began=%s frames=%d keys=%s" % [began, frames, view.parked_arms()])
	view.rules = was_rules


## Owner video: "Killed by Bot 3" over a camera inside a wall. The behind-the-killer framing (`behind`) skipped the lens clearance, so a killcam
## camera placed against a wall stayed in it. Any replay camera ends outside a solid.
func _check_behind_clear(view: KillPovView, cam: Camera3D, aux: PackedFloat32Array, wall_eye: Vector3, wall_dir: Vector3, mask: int) -> void:
	var space := cam.get_world_3d().direct_space_state
	var sunk := wall_eye + wall_dir * 0.35
	if not GSCameraProbe.is_inside(space, sunk, KillPov.CLEAR_RADIUS, mask):
		print("SKIP behind clear: the wall is too thin to sink a camera in")
		_check(true, "a behind-the-killer camera sunk in a wall ends outside it (skipped: wall too thin)")
		return
	cam.look_at_from_position(sunk, sunk + wall_dir)
	for i in 10:
		cam.look_at_from_position(sunk, sunk + wall_dir)
		view.present({"camera": cam, "aux": aux, "fov": 75.0, "behind": true})
		await get_tree().physics_frame
	var inside := GSCameraProbe.is_inside(space, cam.global_position, 0.05, mask)
	view.present({})
	_check(not inside, "a behind-the-killer camera sunk in a wall ends outside it", str(cam.global_position))


## Owner video: the kill view showed Bot 3's machine pistol while Sorrel's battle rifle killed. A recording whose weapon hash reads empty
## (a remote killer whose mirrored weapon was not known yet) left the parked rig of the LAST kill's gun in the killer's hands. No known weapon: no gun.
func _check_unknown_weapon(view: KillPovView, cam: Camera3D, aux: PackedFloat32Array) -> void:
	var held := aux.duplicate()
	held[0] = float(String(&"machine_pistol").hash() & 0xFFFFFF)
	view.present({"camera": cam, "aux": held, "fov": 75.0, "behind": false})
	var first: StringName = view.hands.equipped() if view.hands != null else &"?"
	view.present({})
	var blank := aux.duplicate()
	blank[0] = 0.0
	view.present({"camera": cam, "aux": blank, "fov": 75.0, "behind": false})
	var shown: StringName = view.hands.equipped() if view.hands != null else &"none"
	view.present({})
	_check(first != &"" and shown == &"", "a kill view whose recorded weapon is unknown draws no stale gun from the last kill", "first=%s unknown=%s" % [first, shown])
	# Owner footage: an Assault Rifle kill drawn in bare hands (or, shipped, the last kill's shotgun). The
	# kill event's weapon is drawn while the recording's reads unknown; a recorded one still wins.
	view.kill_weapon = &"rifle"
	view.present({"camera": cam, "aux": blank, "fov": 75.0, "behind": false})
	var fallback: StringName = view.hands.equipped() if view.hands != null else &"none"
	view.present({})
	view.present({"camera": cam, "aux": held, "fov": 75.0, "behind": false})
	var recorded: StringName = view.hands.equipped() if view.hands != null else &"none"
	view.present({})
	view.kill_weapon = &"no_such_gun"
	var dropped := view.kill_weapon
	view.kill_weapon = &""
	_check(fallback == &"rifle" and recorded == &"machine_pistol" and dropped == &"", "an unknown recorded weapon draws the kill's weapon; a recorded one wins; an id without art is ignored",
		"fallback=%s recorded=%s dropped=%s" % [fallback, recorded, dropped])


## Owner video: small dark copies of the player's gun floated in the map, switching and reloading with it, up to one per kill-view rig. A rig parked hidden at a wall kept its wall pass (a CanvasLayer, which no hidden or stopped
## parent hides) on, drawing the view layer (the player's own gun) from the rig's stale camera. Kill views at a wall, with a different weapon each time, then ended: no parked rig may keep that pass on.
func _check_ghost_guns(view: Node, cam: Camera3D, aux: PackedFloat32Array, wall_eye: Vector3, wall_dir: Vector3) -> void:
	var was := get_viewport().get_camera_3d()
	# The live client makes the player's camera current each frame; in a real kill view the replay camera is.
	var client_ran := _client.is_processing()
	_client.set_process(false)
	var ids: Array = AwWeaponArtTable.table().keys()
	var lit := 0
	var ghosts := 0
	for i in 12:
		var held := aux.duplicate()
		held[0] = float(String(ids[i % ids.size()]).hash() & 0xFFFFFF)
		for f in 20:
			cam.current = true
			cam.look_at_from_position(wall_eye, wall_eye + wall_dir)
			view.present({"camera": cam, "aux": held, "fov": 75.0, "behind": false})
			await get_tree().physics_frame
		if not Passes.wall_passes(cam).is_empty():
			lit += 1
		view.present({})
		await get_tree().process_frame
		ghosts += Passes.ghost_passes(view).size()
	_check(lit > 0, "control: the replayed gun at a wall draws its wall pass", "%d of 12" % lit)
	_check(ghosts == 0, "no parked kill-view rig keeps drawing its gun after 12 kill views at a wall", "%d left on" % ghosts)
	_check(Passes.ghost_passes(get_tree().root).is_empty() and Passes.shown_guns(view) == 0, "nor any other hidden view model, and no rig shows a gun", str(Passes.ghost_passes(get_tree().root)))
	cam.current = false
	if was != null:
		was.current = true
	_client.set_process(client_ran)
	await get_tree().process_frame
	_check(Passes.ghost_passes(get_tree().root).is_empty(), "nor once the replay camera is no longer the one on screen")


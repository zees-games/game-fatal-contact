extends RefCounted
## headless_killcam's checks that your own body is what you watch for cl_killview_delay, split out for the size gate.

const FcContent := preload("../game/fc_content.gd")
const KillViewServer := preload("../game/fc_killview_server.gd")
const Spectate := preload("../game/fc_spectate.gd")


## Half a second after a death the camera is in your own dead head (fc_death_eyes), else has your ragdoll in frame; drawn
## either way.
static func check_in_view(suite: Node, me: Object, how: String) -> void:
	await suite._wait(0.5)
	var cam := suite.get_viewport().get_camera_3d()
	var eyes: Object = suite._client.get(&"_death_eyes")
	if eyes != null:
		var anchor := eyes.get(&"_anchor") as Node3D
		var head := Vector3.INF
		if is_instance_valid(anchor):
			var bone: int = eyes.get(&"_bone")
			head = (anchor.global_transform * (anchor as Skeleton3D).get_bone_global_pose(bone)).origin if bone >= 0 \
				else anchor.global_position
		suite._check(cam != null and cam.global_position.distance_to(head) < 0.4, "%s: the view is from your own dead head" % how,
			"camera %s, head %s" % [cam.global_position if cam != null else Vector3.INF, head])
	else:
		var spot: Vector3 = me.body_spot() if me.has_method(&"body_spot") else me.controller.state.position + Vector3.UP * 0.3
		var seen := cam != null and spot != Vector3.INF and cam.is_position_in_frustum(spot) and cam.global_position.distance_to(spot) < 6.0
		suite._check(seen, "%s: the camera has your own body in frame" % how,
			"camera %s looking %s, body %s" % [cam.global_position, -cam.global_basis.z, spot] if cam != null else "no camera")
	var ragdoll: Node = me.get(&"_ragdoll") as Node
	var drawn := 0
	if is_instance_valid(ragdoll):
		for m: MeshInstance3D in ragdoll.find_children("*", "MeshInstance3D", true, false):
			if m.is_visible_in_tree() and m.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				drawn += 1
	suite._check(drawn > 0, "%s: and the body is drawn for its owner, not left shadow only" % how, str(drawn))


## A fall has no killer and no kill view: the camera stays on the body for cl_killview_delay.
static func test_fall_death(suite: Node, gm: Object, me: Object) -> void:
	# Read at the death itself: the watch runs on the wall clock, and a slow death or a late check outlasts it.
	var watch := [0.0]
	var read := func(_d: GSDamage) -> void:
		if suite._client.has_method(&"_death_watch_left"):
			watch[0] = suite._client.call(&"_death_watch_left")
	me.health.died.connect(read)
	for i in 30:
		var fall := GSDamage.make(0, me.player_id, 1000.0, gm.combat.damage_type(FcContent.DAMAGE_FALL))
		fall.tick = gm.current_tick()
		gm.combat.apply_damage(fall)
		if not me.is_alive():
			break
		await suite._wait(0.5)
	suite._check(not me.is_alive(), "a fall kills the local player")
	me.health.died.disconnect(read)
	suite._check(watch[0] > 0.5, "the death watch runs after a fall", str(watch[0]))
	Spectate.killview_delay = 0.0
	var none: float = suite._client.call(&"_death_watch_left") if suite._client.has_method(&"_death_watch_left") else -1.0
	Spectate.killview_delay = 2.0
	suite._check(none == 0.0, "cl_killview_delay 0 waits for nothing", str(none))
	# Somebody else's death starts the final killcam's wait too: the last kill is rarely your own.
	suite._client.call(&"_note_own_death", null)
	var last: float = suite._client.call(&"_final_kill_left")
	suite._check(last > Spectate.finalkill_delay - 0.5, "the final killcam waits after anybody's death", str(last))
	await check_in_view(suite, me, "a fall")
	suite._check(await suite._until(func() -> bool: return me.is_alive(), 15.0), "and the player respawns from the fall")
	await suite._wait(0.1)
	suite._check(suite._client.get(&"_death_eyes") == null, "and the dead head's view ends with the respawn")


## Space while watching your body respawns at once, before the kill view's clip is even in, and no replay follows.
static func test_space_respawns(suite: Node, gm: Object, me: Object, killer: Object) -> void:
	for i in 60:
		gm.combat.apply_damage(suite._lethal(gm, killer, me))
		if not me.is_alive():
			break
		await suite._wait(1.0)
	suite._check(not me.is_alive(), "a bot kills the local player again")
	var died := Time.get_ticks_msec()
	await suite._wait(0.3)
	for down: bool in [true, false]:
		var press := InputEventAction.new()
		press.action = &"ui_accept"
		press.pressed = down
		Input.parse_input_event(press)
	var back: bool = await suite._until(func() -> bool: return me.is_alive(), 15.0)
	var took := Time.get_ticks_msec() - died
	suite._check(back and took < 1500, "Space during the death view respawns at once", "%d ms after the death" % took)
	await suite._wait(2.0)
	suite._check(not suite._client.get(&"killview").is_active(), "and no kill view starts after it")


## On the default respawn time (0, at once) you are still held for your body and the kill view, which starts
## cl_killview_delay after the death, not before and not never.
static func test_default_respawn(suite: Node, gm: Object, me: Object, killer: Object) -> void:
	var was: Array[float] = [gm.config.respawn_delay_sec, gm.match_node.rules.respawn_delay_sec]
	gm.config.respawn_delay_sec = 0.0
	gm.match_node.rules.respawn_delay_sec = 0.0
	await suite._wait(3.5)
	for i in 60:
		gm.combat.apply_damage(suite._lethal(gm, killer, me))
		if not me.is_alive():
			break
		await suite._wait(1.0)
	var died := Time.get_ticks_msec()
	await suite._wait(1.0)
	suite._check(not me.is_alive(), "instant respawn, the default, still leaves you watching your body")
	var kv: Node = suite._client.get(&"killview")
	var played: bool = await suite._until(func() -> bool: return kv.is_active(), 4.0)
	var took := Time.get_ticks_msec() - died
	suite._check(played and took >= 1900, "and its kill view starts 2 s after the death", "%d ms after the death" % took)
	suite._check(await suite._until(func() -> bool: return me.is_alive(), 15.0), "and you respawn after it")
	gm.config.respawn_delay_sec = was[0]
	gm.match_node.rules.respawn_delay_sec = was[1]


## The replay starts cl_killview_delay after the death, so the server holds the respawn that much past its clip.
static func test_respawn_hold(suite: Node) -> void:
	var server := KillViewServer.new(GSKillViewRules.new())
	var held := [0]
	server.hold_fn = func(_victim: Variant, until: int) -> int:
		held[0] = until
		return until
	server.tick_rate = 60
	server._hold(1, 1000)
	var want := 1000 + ceili((Spectate.killview_delay - server.rules.post_seconds) * 60.0)
	suite._check(held[0] == want and held[0] > 1000, "the respawn waits for the delayed replay", "%d, want %d" % [held[0], want])

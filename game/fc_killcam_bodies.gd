extends RefCounted

## FcPlayer hooks for gs-replay's [GSKillcamHost]: how a drawn body is read and posed.

const KillPov := preload("fc_kill_pov.gd")
const KillcamShots := preload("fc_killcam_shots.gd")
const FcPlayer := preload("fc_player.gd")
const FcKillcamNative := preload("fc_killcam_native.gd")
## `cl_killcam_hz`: most recordings of every body's state a second while no replay plays (0: one every frame). The replay
## interpolates between rows, so 30 a second (the kill view's pose rate) draws the same replay as 240; the recording was 0.03 ms a body a frame, 0.94 ms
## a frame at 32 bodies when taken every frame.
static var record_hz: float = 30.0
## `cl_killcam_crowd`: above this many players the recording rate is [member crowd_hz] instead (0: never). Each
## recording reads every body, so its cost grows with the crowd (0.54 ms a frame at 64 players and 30 a second; 0.24 at a
## 16v16's 32). 24 puts a 16v16 in the crowd: 32 was a strict "above", so the 32-player bench never got the crowd rate.
static var crowd_players: int = 24
## `cl_killcam_crowd_hz`: recordings a second above [member crowd_players] (0: every frame). 15 still puts a row under
## every 67 ms, and the replay interpolates between rows.
static var crowd_hz: float = 15.0


## The recording rate for a match of [param players] bodies: [member crowd_hz] above [member crowd_players], else
## [member record_hz]. 0 is every frame.
static func hz_for(players: int) -> float:
	if crowd_players > 0 and players > crowd_players:
		return crowd_hz
	return record_hz
## `cl_killcam_pose_lod`: 1 keeps a body's last recorded pose (no read of its ~43 bones, one engine call each) while its
## figure's animation LOD step (gs-player-char `anim_step`, 2+ for a far, offscreen or unseen body) has not run out since
## that read; 0 reads every body at every pose. A near body on screen is step 1, so always read.
static var pose_lod: bool = true
# Player instance id -> the process frame of its body's last pose read, for [member pose_lod].
static var _pose_read_at: Dictionary = {}
## Where each body was last put, [feet, yaw], so an unchanged frame writes nothing.
static var _placed: Dictionary = {}
## Metres under a replayed body's feet that still count as standing: a stair step down is not a fall.
const GROUND_REACH := 0.35
static var _ground_query: PhysicsRayQueryParameters3D = null
static var _ground_own: Array[RID] = [RID()]
## Marks a body built hidden ahead of the replay (see [method prewarm_body]).
const PREWARM_META := &"killcam_body_prewarmed"
static var _pose_read_pruned: int = 16

const SKIP_ACTIONS: PackedStringArray = ["gs_fps_jump", "arena_fire", "ui_cancel"]
const SEQ_RANGE := 4096
const SEQ_META := &"killcam_seen_seq"
const ALIVE_META := &"killcam_seen_alive"
const FALL_META := &"killcam_ragdoll"
const HIDDEN_META := &"killcam_hidden_ragdolls"
## Aux columns in a state row (5 + aux index).
const ROW_WEAPON := 5
const ROW_FIRE_SEQ := 7
const ROW_FIRE_KIND := 8


## Gives [param host] Fatal Contact's skip keys and body hooks. [param yard_fn] returns the client's GSPlayerRagdolls (or null).
static func configure(host: GSKillcamHost, yard_fn: Callable = Callable(), shots: KillcamShots = null) -> void:
	host.log_channel = "arena.killcam"
	host.skip_actions = SKIP_ACTIONS
	host.skip_hint = "Jump or Fire to skip"
	host.state_fn = state_of
	if GSAddonApi.build_level("gs_replay") >= 15 and FcKillcamNative.available():
		host.set(&"rows_for", host.state_fn)
		host.set(&"rows_fn", FcKillcamNative.record)
	if shots != null:
		shots.state_fn = state_of
	host.place_body_fn = place_body
	host.restore_body_fn = restore_body
	if GSAddonApi.build_level("gs_replay") >= 7:  # older hosts replay bodies by speed only
		host.set(&"pose_fn", pose_of)
		host.set(&"apply_pose_fn", apply_pose)
		if GSAddonApi.build_level("gs_replay") >= 10:
			host.set(&"pose_fn", read_pose)
			host.set(&"pose_unchanged_fn", pose_unchanged)
			if GSAddonApi.build_level("gs_replay") >= 16 and FcKillcamNative.poses_available():
				host.set(&"poses_for", host.get(&"pose_fn"))
				host.set(&"unchanged_for", host.get(&"pose_unchanged_fn"))
				host.set(&"poses_fn", read_poses)
	if GSAddonApi.build_level("gs_replay") >= 8:
		var tell := func(p: Node, ra: Array, rb: Array, alpha: float, is_victim: bool) -> void:
			var again: Array = host.get(&"_again")
			var at: float = float((again[0] as Dictionary).get("time", -1.0)) if not again.is_empty() else -1.0
			replay_events(p, ra, rb, alpha, is_victim, yard_fn.call() if yard_fn.is_valid() else null, shots, at,
				host.buffer.newest_time() - at if at >= 0.0 else -1.0)
		host.set(&"event_fn", tell)
		if GSAddonApi.build_level("gs_replay") >= 17 and FcKillcamNative.draws_replays():
			host.set(&"place_for", host.place_body_fn)
			host.set(&"apply_for", host.get(&"apply_pose_fn"))
			host.set(&"event_for", tell)
			host.set(&"draw_fn", draw_bodies)


## [code]GSKillcamHost.draw_fn[/code]: [method place_body], [method apply_pose] and [method replay_events] for the bodies
## that need no script.
static func draw_bodies(host: Object, drawn: Dictionary, cull: Array, left: Dictionary) -> int:
	return FcKillcamNative.draw(host, drawn, cull, left, _placed)


## What a body did between two recorded rows: its muzzle flash and tracer for each new shot, and the death ragdoll
## the frame a body's row turns dead. [param ago] is how many seconds back the drawn moment is: the corpses that fell since
## are hidden until the replay gets to their deaths, the older ones stay where they lie.
static func replay_events(p: Node, ra: Array, rb: Array, alpha: float, is_victim: bool, yard: Variant, shots: KillcamShots = null, at: float = -1.0, ago: float = -1.0) -> void:
	var row := rb if alpha >= 0.5 else ra
	if row.size() > ROW_WEAPON and p is FcPlayer:
		_replay_gun(p as FcPlayer, row)
	if row.size() > ROW_FIRE_KIND:
		var seq := int(row[ROW_FIRE_SEQ])
		var seen: int = p.get_meta(SEQ_META, -1)
		# Most calls see no new shot: the meta is only written when the counter moved (or on the first sight).
		if seen != seq:
			p.set_meta(SEQ_META, seq)
			if seen < 0:
				seen = seq
			var fresh := posmod(seq - seen, SEQ_RANGE)
			var body: Node3D = p.get(&"body_mesh")
			var held: Node3D = p.get(&"held")
			if fresh < SEQ_RANGE / 2 and body != null and body.visible and held != null:
				var kind := int(row[ROW_FIRE_KIND])
				var recoil: Vector2 = FcPlayer.WATCHED_RECOIL.get(kind, Vector2(0.6, 0.1))
				# The recorded shot (where the gun stood and pointed) draws the flash, tracer and spark; without one the
				# held weapon draws its own from where it points now.
				var shot := shots.take(int(p.get(&"player_id")), at) if shots != null and at >= 0.0 else {}
				if shot.is_empty():
					held.call(&"on_fired", recoil, kind)
				else:
					held.call(&"on_fired", recoil, kind, false)
					shots.play_shot(shot, p, kind)
	var alive: bool = row[3]
	var was: bool = p.get_meta(ALIVE_META, alive)
	p.set_meta(ALIVE_META, alive)
	if not (yard is GSPlayerRagdolls):
		return
	if is_victim and ago >= 0.0 and not p.has_meta(HIDDEN_META):
		_hide_since(p, yard as GSPlayerRagdolls, Time.get_ticks_msec() - int(ago * 1000.0))
	if was and not alive and not p.has_meta(FALL_META):
		var body: Node3D = p.get(&"body_mesh")
		if body != null:
			_fall(p, body, ra, rb, alpha, yard as GSPlayerRagdolls)


## Hides the corpses that fell after [param since_ms], noted on [param p] for [method _forget].
static func _hide_since(p: Node, yard: GSPlayerRagdolls, since_ms: int) -> void:
	var hidden: Array = []
	for old: GSPlayerRagdoll in yard.live():
		if old.visible and int(old.get_meta(&"fell_ms", 0)) >= since_ms:
			old.visible = false
			hidden.append(old)
	p.set_meta(HIDDEN_META, hidden)


## The gun a replayed body carries: the recorded one while the row has it alive. The live player may be dead, down or
## holding something else by now, which hid the gun or drew the wrong one.
static func _replay_gun(p: FcPlayer, row: Array) -> void:
	if p.body_mesh != null and p.body_mesh.visible and bool(row[3]):
		# A row that names no gun this client knows leaves the one in the hands, whose class the replayed shots are drawn with.
		var id := KillPov.weapon_of(float(row[ROW_WEAPON]))
		if id != &"":
			p.replay_gun(id)
	elif p.replaying_gun and p.held != null:
		p.held.visible = false


static func _fall(p: Node, body: Node3D, ra: Array, rb: Array, alpha: float, yard: GSPlayerRagdolls) -> void:
	body.global_position = (ra[0] as Vector3).lerp(rb[0], alpha)
	body.global_basis = Basis(Vector3.UP, lerp_angle(deg_to_rad(ra[1]), deg_to_rad(rb[1]), alpha))
	var was_shown := body.visible
	body.visible = true
	var made: Variant = p.call(&"fall_body", yard, p.get_meta(&"last_death") if p.has_meta(&"last_death") else GSPlayerDeath.new(), false)
	body.visible = was_shown
	if made != null:
		p.set_meta(FALL_META, made)


## Puts back what [method replay_events] changed on [param p]: the ragdoll it made, the ones it hid, its counters.
static func _forget(p: Node) -> void:
	_placed.erase(p.get_instance_id())
	if p is FcPlayer:
		(p as FcPlayer).replay_gun_over()
	var made: Variant = p.get_meta(FALL_META) if p.has_meta(FALL_META) else null
	if is_instance_valid(made) and made is Node:
		(made as Node).queue_free()
	for old: Variant in (p.get_meta(HIDDEN_META) if p.has_meta(HIDDEN_META) else []):
		if is_instance_valid(old) and old is Node3D:
			(old as Node3D).visible = true
	for key: StringName in [SEQ_META, ALIVE_META, FALL_META, HIDDEN_META]:
		if p.has_meta(key):
			p.remove_meta(key)


## [method pose_of], noting when, for [method pose_unchanged].
static func read_pose(p: Node) -> PackedFloat32Array:
	var now := Engine.get_process_frames()
	_pose_read_at[p.get_instance_id()] = now
	_prune_reads(now)
	return pose_of(p)


## [method pose_unchanged] and [method read_pose] of every body in one gs-sim call, for [code]GSKillcamHost.poses_fn[/code]:
## how many poses it kept, then the places left for those two.
static func read_poses(players: Array, ids: Array, last: Dictionary, held: Dictionary) -> PackedInt32Array:
	var left := FcKillcamNative.record_poses(players, ids, last, held, _pose_read_at, pose_lod)
	_prune_reads(Engine.get_process_frames())
	return left


static func _prune_reads(now: int) -> void:
	# Players who left are dropped once the table has doubled since the last sweep.
	if _pose_read_at.size() > _pose_read_pruned * 2:
		for id: int in _pose_read_at.keys():
			if now - int(_pose_read_at[id]) > 600:
				_pose_read_at.erase(id)
		_pose_read_pruned = maxi(16, _pose_read_at.size())


## Whether the pose [method read_pose] last took is kept again ([member pose_lod]): the body is still shown and its
## figure's animation step has not run out since. False sends the host to read it.
static func pose_unchanged(p: Node) -> bool:
	if not pose_lod:
		return false
	var at: int = _pose_read_at.get(p.get_instance_id(), -1)
	if at < 0:
		return false
	if p is FcPlayer:
		var fp := p as FcPlayer
		if fp.figure == null or fp.body_mesh == null or not fp.body_mesh.visible:
			return false
		return Engine.get_process_frames() - at < fp.figure.anim_step
	var figure: Object = p.get(&"figure")
	var body: Node3D = p.get(&"body_mesh")
	if figure == null or body == null or not body.visible:
		return false
	return Engine.get_process_frames() - at < int(figure.get(&"anim_step"))


## The body's skeleton pose as drawn; none for a body nobody sees (a first-person player's own).
static func pose_of(p: Node) -> PackedFloat32Array:
	if p is FcPlayer:
		var fp := p as FcPlayer
		if fp.body_mesh == null or not fp.body_mesh.visible or fp.figure == null:
			return PackedFloat32Array()
		return fp.figure.pose_record()
	var body: Node3D = p.get(&"body_mesh")
	var figure: Object = p.get(&"figure")
	if body == null or not body.visible or figure == null or not figure.has_method(&"pose_record"):
		return PackedFloat32Array()
	return figure.call(&"pose_record")


static func apply_pose(p: Node, a: PackedFloat32Array, b: PackedFloat32Array, alpha: float) -> void:
	var figure: Object = p.get(&"figure")
	if figure != null and figure.has_method(&"pose_apply"):
		var _drawn: bool = figure.call(&"pose_apply", a, b, alpha)


# [feet, yaw, pitch, alive, eye height]: where the body was drawn, not where the tick put it.
static func state_of(p: Node) -> Array:
	if p is FcPlayer:
		return _player_state(p as FcPlayer)
	var controller: GSFpsController = p.get(&"controller")
	if controller == null:
		return []
	var st := controller.state
	var eye_h := 1.6
	if controller.motor != null:
		eye_h = controller.motor.eye_position(st).y - st.position.y
	var yaw := st.yaw
	var pitch := st.pitch
	var feet := (p as Node3D).global_position
	var view: Node3D = p.get(&"view")
	var body: Node3D = p.get(&"body_mesh")
	if p.get(&"camera") != null and view != null:
		var look: Variant = p.get(&"view_now")
		if look is Vector2:
			yaw = (look as Vector2).x
			pitch = (look as Vector2).y
		feet = view.global_position - Vector3(0.0, eye_h, 0.0)
	elif body != null and bool(p.get(&"interpolate_body")) and p.has_method(&"_render_position"):
		# Where present() draws this body, from the controller and not from the body: a kill view poses bodies from history, and one the remote LOD skips this frame still stands where the replay put it.
		# Reading that back recorded seconds-old positions as now, more of them the more bots are thinned, and the next replay drew bodies jumping between the two.
		feet = p.call(&"_render_position", float(p.get(&"drawn_alpha")))
	return [feet, yaw, pitch, bool(p.call(&"is_alive")), eye_h] + Array(KillPov.aux_of_tick(p))


## [method state_of] for a Fatal Contact player, by typed members: the kill view records every body each sampled frame, and the
## reflective reads (a [code]get[/code] per member) were most of that record's cost at 127 bots. Same row, same order.
static func _player_state(p: FcPlayer) -> Array:
	var controller := p.controller
	if controller == null:
		return []
	var st := controller.state
	var eye_h := 1.6
	if controller.motor != null:
		eye_h = controller.motor.eye_position(st).y - st.position.y
	var yaw := st.yaw
	var pitch := st.pitch
	var feet := p.global_position
	if p.camera != null and p.view != null:
		if p.view_now is Vector2:
			var look: Vector2 = p.view_now
			yaw = look.x
			pitch = look.y
		feet = p.view.global_position - Vector3(0.0, eye_h, 0.0)
	elif p.body_mesh != null and p.interpolate_body:
		feet = p._render_position(p.drawn_alpha)
	var row: Array = [feet, yaw, pitch, p.is_alive(), eye_h]
	row.append_array(Array(KillPov.aux_of_tick(p)))
	return row


static func restore_body(p: Node, saved: Array) -> void:
	_forget(p)
	var body: Node3D = p.get(&"body_mesh")
	if body != null:
		body.transform = saved[0]
		# A remote body saved hidden while down is alive again by now: the respawn drew it, and the
		# snapshot would leave a live bot invisible. A body attached for the replay stays hidden after it.
		body.visible = saved[1] or (saved.size() < 3 and bool(p.call(&"is_alive")))


## The player's crouch fraction (x) and slide (y, 1 or 0) now: the replay hands a hidden body no
## recorded pose, so its live stance is the nearest thing to what it was doing.
static func _stance_of(p: Node) -> Vector2:
	var controller: GSFpsController = p.get(&"controller")
	if controller == null:
		return Vector2.ZERO
	return Vector2(controller.state.crouch_fraction, 1.0 if controller.state.is_sliding() else 0.0)


## Whether [param p]'s body put at [param feet] has ground under it. The replay hands over no air state, and a jump
## replayed as standing ran or crouched on nothing.
static func over_ground(p: Node, feet: Vector3) -> bool:
	var controller: GSFpsController = p.get(&"controller")
	var body := p as Node3D
	if controller == null or controller.tunables == null or body == null or not body.is_inside_tree():
		return true
	if _ground_query == null:
		_ground_query = PhysicsRayQueryParameters3D.new()
	_ground_query.from = feet + Vector3.UP * 0.4
	_ground_query.to = feet + Vector3.DOWN * GROUND_REACH
	_ground_query.collision_mask = controller.tunables.collision_mask
	# Dead or not, the player's own collider stands where it lives, not where the replay draws it.
	var own := p as CollisionObject3D
	_ground_own[0] = own.get_rid() if own != null else RID()
	_ground_query.exclude = _ground_own
	return not body.get_world_3d().direct_space_state.intersect_ray(_ground_query).is_empty()


## Builds a first-person player's own body now, hidden, so the replay's first frame does not (it is the one node-building cost of the kill view's switch).
static func prewarm_body(p: Node) -> void:
	if p.get(&"body_mesh") != null:
		return
	p.call(&"attach_body_mesh", Color.WHITE, p.get(&"avatar"))
	var body: Node3D = p.get(&"body_mesh")
	if body != null:
		body.visible = false
		p.set_meta(PREWARM_META, true)


static func place_body(p: Node, feet: Vector3, yaw: float, shown: bool, pitch: float, speed: float, touched: Dictionary) -> void:
	var body: Node3D = p.get(&"body_mesh")
	var attached := false
	if body == null:
		if not shown:
			return
		p.call(&"attach_body_mesh", Color.WHITE, p.get(&"avatar"))
		body = p.get(&"body_mesh")
		attached = true
		if body == null:
			return
	if not touched.has(p):
		# A body attached only for the replay (a first-person player's own) goes back hidden.
		attached = attached or (p.has_meta(PREWARM_META) and not body.visible)
		touched[p] = [body.transform, false if attached else body.visible] + ([true] if attached else [])
	body.visible = shown
	if not shown:
		_placed.erase(p.get_instance_id())
		return
	var figure: Node3D = p.get(&"figure")
	var id := p.get_instance_id()
	var last: Array = _placed.get(id, [])
	var same: bool = last.size() == 2 and last[0] == feet and last[1] == yaw and body.global_position == feet
	if not same:
		body.global_position = feet
		body.global_basis = Basis(Vector3.UP, deg_to_rad(yaw))
		_placed[id] = [feet, yaw]
	if figure == null:
		return
	if not same:
		figure.set(&"hide_head", false)
		figure.position = Vector3.ZERO
	# A body hidden before the replay had no pose recorded: animated here by the frame's real
	# time, since a clip switched with none left to blend in draws the rest pose.
	if not bool(touched[p][1]):
		var stance := _stance_of(p)
		figure.call(&"set_motion", {"on_floor": over_ground(p, feet), "alive": true, "aim": deg_to_rad(pitch),
			"crouched": stance.x > 0.5, "crouch": stance.x, "sliding": stance.y > 0.5})
		figure.call(&"animate", speed, figure.call(&"frame_delta"))

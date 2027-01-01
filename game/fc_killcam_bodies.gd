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
static var _events := GSSimFcKillcamLog.new()
## Marks a body built hidden ahead of the replay (see [method prewarm_body]).
const PREWARM_META := &"killcam_body_prewarmed"
static var _pose_read_pruned: int = 16

const SKIP_ACTIONS: PackedStringArray = ["gs_fps_jump", "arena_fire", "ui_cancel"]

## Gives [param host] Fatal Contact's skip keys and body hooks. [param yard_fn] returns the client's GSPlayerRagdolls (or null).
static func configure(host: GSKillcamHost, yard_fn: Callable = Callable(), shots: KillcamShots = null) -> void:
	host.log_channel = "arena.killcam"
	host.skip_actions = SKIP_ACTIONS
	host.skip_hint = "Jump or Fire to skip"
	host.state_fn = state_of
	if GSAddonApi.build_level("gs_replay") >= 15 and FcKillcamNative.available():
		host.set(&"rows_for", host.state_fn)
		host.set(&"rows_fn", _events.capture_rows)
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
				host.set(&"poses_fn", _events.capture_poses)
	if GSAddonApi.build_level("gs_replay") >= 8:
		var tell := _events.replay_event.bind(host, yard_fn, shots)
		host.set(&"event_fn", tell)
		if GSAddonApi.build_level("gs_replay") >= 17 and FcKillcamNative.draws_replays():
			host.set(&"place_for", host.place_body_fn)
			host.set(&"apply_for", host.get(&"apply_pose_fn"))
			host.set(&"event_for", tell)
			host.set(&"draw_fn", _events.draw_bodies)


## Gives [param host] the players of [param client]'s game to record and replay.
static func read_players(host: GSKillcamHost, client: Object) -> void:
	host.players_fn = _events.every.bind(client)
	host.player_for_fn = _events.player_for.bind(client)


## [code]GSKillcamHost.draw_fn[/code]: [method place_body], [method apply_pose] and [method replay_events] for the bodies
## that need no script.
static func draw_bodies(host: Object, drawn: Dictionary, cull: Array, left: Dictionary) -> int:
	return _events.draw_bodies(host, drawn, cull, left)


## What a body did between two recorded rows: its muzzle flash and tracer for each new shot, and the death ragdoll
## the frame a body's row turns dead. [param ago] is how many seconds back the drawn moment is: the corpses that fell since
## are hidden until the replay gets to their deaths, the older ones stay where they lie.
static func replay_events(p: Node, ra: Array, rb: Array, alpha: float, is_victim: bool, yard: Variant, shots: KillcamShots = null, at: float = -1.0, ago: float = -1.0) -> void:
	GSSimFcKillcamLog.replay_row(p, ra, rb, alpha, is_victim, yard, shots, at, ago)


## [method pose_of], noting when, for [method pose_unchanged].
static func read_pose(p: Node) -> PackedFloat32Array:
	var now := Engine.get_process_frames()
	_pose_read_at[p.get_instance_id()] = now
	_prune_reads(now)
	return pose_of(p)


## [method pose_unchanged] and [method read_pose] of every body in one gs-sim call, for [code]GSKillcamHost.poses_fn[/code]:
## how many poses it kept, then the places left for those two.
static func read_poses(players: Array, ids: Array, last: Dictionary, held: Dictionary) -> PackedInt32Array:
	return _events.capture_poses(players, ids, last, held)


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
	return GSSimFcKillcamLog.pose_unchanged(p, _pose_read_at, pose_lod)


## The body's skeleton pose as drawn; none for a body nobody sees (a first-person player's own).
static func pose_of(p: Node) -> PackedFloat32Array:
	return GSSimFcKillcamLog.body_pose(p)


static func apply_pose(p: Node, a: PackedFloat32Array, b: PackedFloat32Array, alpha: float) -> void:
	GSSimFcKillcamLog.apply_pose(p, a, b, alpha)


# [feet, yaw, pitch, alive, eye height]: where the body was drawn, not where the tick put it.
# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
static func state_of(p: Node) -> Array:
	return GSSimFcKillcamLog.body_state(p)


# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
static func restore_body(p: Node, saved: Array) -> void:
	GSSimFcKillcamLog.restore_body(p, saved, _placed)


static func over_ground(p: Node, feet: Vector3) -> bool:
	return GSSimFcKillcamLog.over_ground(p, feet)


## Builds a first-person player's own body now, hidden, so the replay's first frame does not (it is the one node-building cost of the kill view's switch).
static func prewarm_body(p: Node) -> void:
	if p.get(&"body_mesh") != null:
		return
	p.call(&"attach_body_mesh", Color.WHITE, p.get(&"avatar"))
	var body: Node3D = p.get(&"body_mesh")
	if body != null:
		body.visible = false
		p.set_meta(PREWARM_META, true)


# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
static func place_body(p: Node, feet: Vector3, yaw: float, shown: bool, pitch: float, speed: float, touched: Dictionary) -> void:
	GSSimFcKillcamLog.place_body(p, feet, yaw, shown, pitch, speed, touched, _placed)



@tool
extends "fc_player_sim.gd"

## Sway, bob and the aim, for the hands under the camera. The pose's own camera punch (`view_punch`) is not added to the camera: the camera's recoil is
## FcRecoilView's, exactly the bullet's offset, so the crosshair is where the shots go (fc-hitreg-vertical-1).
func _present_view_model(drawn: GSFpsState) -> void:
	_aim_fov_scale = 1.0
	_view_fov_scale = 1.0
	_scope_breath = Vector2.ZERO
	if weapons == null or weapons.view_model() == null:
		return

	var view_model := weapons.view_model()
	# Nothing in the hands of somebody who is dead, watching someone else, or seen from behind.
	view_model.visible = is_alive() and camera.current and not third_person and not chase_view and not hands_covered

	weapons.drive_view(
		Vector2(drawn.yaw, drawn.pitch),
		drawn.horizontal_speed(),
		drawn.is_grounded(),
		drawn.is_crouched(),
		0.0 if drawn.is_wall_running() else NAN
	)

	# Aiming down: the hands come up, and the lens zooms by what the weapon's art says,
	# from the player's own field of view so a zoom never compounds. Dead or watching
	# somebody else, nobody is aiming.
	var hands := view_model
	if hands != null:
		hands.aim(aim_held and is_alive() and camera.current)
		FcScopePrefs.apply(hands)
		FcScopeBody.apply(hands)
		_aim_fov_scale = hands.aim_fov_scale()
		_view_fov_scale = hands.view_fov_scale()
		_scope_breath = Vector2.ZERO if sway_moves_aim else hands.scope_breath_angles()


## The process frame the last [GSSpawnBubble3D] was made on: [method _present_bubble] makes one a frame.
static var _bubble_made_frame := -1
## A replay camera (kill view, final killcam) is on screen. It poses bodies where they were; a bubble follows the live
## body, so none is drawn: they stood empty across the replay. See [method set_replay_on_screen].
static var replay_on_screen := false

## Told each frame by the client. Bubbles already up are hidden here, as a thinned body may not be presented.
static func set_replay_on_screen(on: bool, bodies: Array) -> void:  # perf-lint: allow untyped_array FcPlayer, which a base cannot name
	if on and not replay_on_screen:
		for body: Node3D in bodies:
			var bubble := body.get(&"protection_bubble") as GSSpawnBubble3D  # perf-lint: allow dynamic_call once a replay
			if bubble != null:
				bubble.sync(false)
	replay_on_screen = on

## Draws [member protected_view] as a bubble round the body. Not on your own camera (inside it you would
## see nothing but its inner edge), and only while alive.
func _present_bubble(at: Vector3) -> void:
	var want := protected_view and not replay_on_screen and is_alive() and not _respawn_hidden and (body_mesh == null or body_mesh.visible) and not (camera != null and camera.current) and not beyond_figure
	if not want:
		if protection_bubble != null:
			protection_bubble.sync(false)
		return
	if protection_bubble == null:
		# A new bubble compiles its own shader, 26 ms on staging02: a map change respawning 31
		# bodies at once made 300-400 ms frames. One a frame; the rest show over the next few.
		if Engine.get_process_frames() == _bubble_made_frame:
			return
		_bubble_made_frame = Engine.get_process_frames()
		protection_bubble = GSSpawnBubble3D.new()
		protection_bubble.name = "SpawnBubble"
		add_child(protection_bubble)
	protection_bubble.global_position = at
	protection_bubble.sync(true)


## Draws [member beacon], and says when it pings. [b]Only while alive.[/b] The flag outlives a death — gs-moderation re-applies it on the
## respawn — but a ring round a corpse that is about to vanish marks nothing, and a column over a spectating player's last position points everybody at an empty floor.
## Placed at the DRAWN position, which is the render state on the local player and the interpolated one on a remote player, for the reason [GSFxBeacon] is top level.
func _present_beacon(delta: float, at: Vector3) -> void:
	if not beacon or not is_alive() or _respawn_hidden:
		if beacon_marker != null:
			beacon_marker.queue_free()
			beacon_marker = null
		return

	if beacon_marker == null:
		beacon_marker = GSFxBeacon.new()
		beacon_marker.name = "Beacon"
		# Red-orange, the colour nothing else in a dev-textured Fatal Contact is. Ping off: the game
		# plays its own catalogue ping (BEACON_SOUND) from advance()'s return, so the node's
		# would be heard twice.
		beacon_marker.colour = Color(1.0, 0.28, 0.18)
		beacon_marker.ring_radius = 0.78
		beacon_marker.column_height = 14.0
		beacon_marker.column_base = 2.1
		beacon_marker.ping_enabled = false
		add_child(beacon_marker)

	beacon_marker.local_view = camera != null
	beacon_marker.global_position = at

	if beacon_marker.advance(delta):
		beacon_pulsed.emit(at)

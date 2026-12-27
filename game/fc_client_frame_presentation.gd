extends "fc_client_setup.gd"

const FcFreeCamClip := preload("fc_free_cam_clip.gd")
const FcProjectiles := preload("fc_projectiles.gd")

## What the renderer drew last frame, and the lights that cast shadows: the web's budget is draw calls.
func _render_cost() -> Dictionary:
	var lights := 0
	var casters := 0
	var shown := 0
	var local := 0
	for l in get_tree().root.find_children("*", "Light3D", true, false):
		lights += 1
		var light := l as Light3D
		if light.shadow_enabled:
			casters += 1
		if light.is_visible_in_tree():
			shown += 1
			if light is OmniLight3D or light is SpotLight3D:
				local += 1
	var vp := get_viewport().get_viewport_rid()
	return {
		"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"objects": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
		"prims": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"lights": lights,
		"lights_on": shown,
		"local_lights_on": local,
		"shadow_lights": casters,
		"vp_cpu_ms": snappedf(RenderingServer.viewport_get_measured_render_time_cpu(vp), 0.01),
		"setup_cpu_ms": snappedf(RenderingServer.get_frame_setup_time_cpu(), 0.01),
	}

## Times the draw itself, from `frame_pre_draw` to `frame_post_draw`, as the probe's "draw"
## section: on the web the draw runs on the same thread as the scripts, so it is part of the frame.
## Wired once, and only while the probe runs.
var _draw_at_usec := 0

func _watch_draw() -> void:
	if FcFrameProbe.interval <= 0.0 or RenderingServer.frame_post_draw.is_connected(_on_post_draw):
		return
	RenderingServer.frame_pre_draw.connect(_on_pre_draw)
	RenderingServer.frame_post_draw.connect(_on_post_draw)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)

func _on_pre_draw() -> void:
	_draw_at_usec = Time.get_ticks_usec()

func _on_post_draw() -> void:
	if _draw_at_usec > 0:
		FcFrameProbe.add(&"draw", _draw_at_usec)
		_draw_at_usec = 0

## The round trip and the input lead beside a frame report: a stalled frame shows up in
## both before it shows up anywhere else.
func _probe_extra() -> Dictionary:
	if net == null or _offline:
		return _render_cost()
	var clock := net.clock.describe()
	var out := _render_cost()
	out.merge({
		"rtt_ms": int(net.stats.rtt_percentile(0.5)),
		"link_rtt_ms": int(FcNetBridge.link_rtt_ms(link)) if link != null else -1,
		"lead": net.clock.tick - net.clock.server_tick(),
		"snaps": clock.get("snaps", 0),
		"lost_ms": clock.get("lost_ms", 0),
	})
	return out

func _on_launched(at: Vector3, direction: Vector3, _weapon_id: StringName) -> void:
	if presentation != null:
		presentation.on_backblast(FcPresentation.facing(at, direction))

func _on_detonated(at: Vector3, spawn: GSWeaponSpawn) -> void:
	if presentation != null:
		presentation.on_explosion(at, camera_position(), spawn.id)
		if _hurt_sway != null and _hurt_sway.stun.BLASTS.has(spawn.id):
			presentation.on_concussed(_hurt_sway.concuss(at, game.ragdoll_rules.collision_mask))

## A thrown grenade's spoon leaves as it does.
func _on_thrown(spawn: GSWeaponSpawn) -> void:
	if presentation != null and spawn.fuse_ticks > 0 and FcProjectiles.THROWN.has(spawn.id):
		presentation.on_grenade_thrown(spawn.origin)

## A flying grenade struck something ([param heard] above 0, its speed into it) or is rolling (below 0): heard on what
## it is against.
# hot-script: a knock or a few rolls a second a grenade, client sound only
func _on_knocked(at: Vector3, heard: float, away: Vector3) -> void:
	if presentation == null or game == null or player == null or player.camera == null:
		return
	var toward := -away if heard > 0.0 else Vector3.DOWN
	var ray := PhysicsRayQueryParameters3D.create(at - toward * 0.15, at + toward * 0.6,
		game.ragdoll_rules.collision_mask)
	var hit := player.camera.get_world_3d().direct_space_state.intersect_ray(ray)
	var surface: StringName = &"" if hit.is_empty() else GSAudioFootsteps.surface_of_collider(hit.collider, hit.shape)
	presentation.on_grenade_knock(at, surface, heard)

## Where [param id]'s gun muzzle is: the first-person rig's for you in first person (the gun you see), the held gun's for
## everyone else and for you in third person ([method muzzle_from_rig]).
func _muzzle_of_entity(id: int) -> Variant:
	var who: FcPlayer = player if player != null and player.player_id == id else (game.player_for(id) if game != null else null)
	if who == null:
		return null
	if muzzle_from_rig(who == player, who.third_person) and who.weapons != null:
		return who.weapons.muzzle_transform().origin
	var held: Variant = who.get(&"held")
	if held is Object and (held as Object).has_method(&"muzzle_transform"):
		return ((held as Object).call(&"muzzle_transform") as Transform3D).origin
	return null

## Whether a launch starts at the first-person rig's muzzle: yours ([param mine]) in first person only. In third person the
## rig's view model is hidden at the eye and the gun the camera sees is the held one.
static func muzzle_from_rig(mine: bool, third_person: bool) -> bool:
	return mine and not third_person

## Points the drawing and the explosions at whichever projectile layer the game has now. Every frame and cheap: a map
## change builds a new layer on the authority, and one connected once at boot would go deaf after it.
# hot-script: signal wiring only, no per-projectile work
func _watch_projectiles() -> void:
	var layer: RefCounted = game.projectiles if game != null else null

	if projectile_view != null:
		projectile_view.projectiles = layer
		if not projectile_view.muzzle_of.is_valid():
			projectile_view.muzzle_of = _muzzle_of_entity
		if not projectile_view.launched.is_connected(_on_launched):
			projectile_view.launched.connect(_on_launched)
		if not projectile_view.knocked.is_connected(_on_knocked):
			projectile_view.knocked.connect(_on_knocked)

	if layer == _heard_projectiles:
		return

	_heard_projectiles = layer

	if layer != null and not layer.detonated.is_connected(_on_detonated):
		layer.detonated.connect(_on_detonated)
	if layer != null and not layer.launched.is_connected(_on_thrown):
		layer.launched.connect(_on_thrown)

## The spectator's key hint: how to leave free flight, or how to start it when this spectator may.
static func roam_hint_for(roaming: bool, can_roam: bool) -> String:
	return "Back to players" if roaming else ("Free camera" if can_roam else "")

## Whether the screen shows a replay (the kill view or final killcam): live pickup prompts do not belong over it.
func _in_replay_view() -> bool:
	return is_inside_tree() and KillPovRules.is_replay_camera(get_viewport().get_camera_3d())

const FcMapIo := preload("fc_map_io.gd")
## How often the use prompt's ray is cast, in milliseconds: a prompt 50 ms late reads the same, and it was a ray every frame.
const PICKUP_HINT_MSEC := 50
var _pickup_hint_msec: int = -PICKUP_HINT_MSEC
var _pickup_hint_text: String = ""

## The prompt for the dropped weapon in front of the player, which the use key takes; empty when none.
func _pickup_hint() -> String:
	if game.map_io == null or player == null or not player.is_alive():
		_pickup_hint_msec = -PICKUP_HINT_MSEC
		return ""
	var now := Time.get_ticks_msec()
	if now - _pickup_hint_msec >= PICKUP_HINT_MSEC:
		_pickup_hint_msec = now
		_pickup_hint_text = _aimed_hint()
	return _pickup_hint_text

## The usable map entity under the crosshair and in reach, by one ray; empty when none.
func _aimed_hint() -> String:
	if player.camera != null:
		var io: FcMapIo = game.map_io
		var aimed := io.aim_from(player.camera.global_position, -player.camera.global_basis.z)
		if not aimed.is_empty() and io.use.in_reach(aimed):
			return String(aimed["label"])
	return ""

static func _strength(action: StringName) -> float:
	return Input.get_action_strength(action) if InputMap.has_action(action) else 0.0

## The physics space the free camera is clipped in, taken when a roam starts.
var _free_space: PhysicsDirectSpaceState3D

## One frame of the free camera: the mouse turn folded in, then the movement keys. Seeded from
## where the camera was on the first frame of a roam, so it starts where the spectator looked.
func _fly_free_camera(id: int, current: Transform3D) -> Transform3D:
	if _free_cam == null:
		_free_cam = GSSpectatorFreeCam.new()
		_free_cam.rules = game.spectate_rules
		_free_cam.seed_from(current)
		# Once per fly: the space the camera is clipped in (null outside the tree, which clips nothing).
		_free_space = player.camera.get_world_3d().direct_space_state if player.camera.is_inside_tree() else null  # perf-lint: allow singleton_lookup once per roam start
	var tunables := player.controller.tunables if player.controller != null else null
	var sens := deg_to_rad(tunables.mouse_sensitivity) if tunables != null else 0.0025
	_free_cam.look(Vector2(-_roam_look.x, -_roam_look.y) * sens)
	_roam_look = Vector2.ZERO
	var move := Vector3(
		_strength(&"gs_fps_right") - _strength(&"gs_fps_left"),
		_strength(&"gs_fps_jump") - _strength(&"gs_fps_crouch"),
		_strength(&"gs_fps_forward") - _strength(&"gs_fps_back"),
	)
	if not mouse_drives_view():
		move = Vector3.ZERO
	var from := _free_cam.position
	var pose := _free_cam.step(move, _held(FcBindings.DASH), _held(FcBindings.WALK), get_process_delta_time())
	# gs-spectate's free cam reads no level: keep it out of the brushes ([FcFreeCamClip]).
	_free_cam.position = FcFreeCamClip.clip(_free_space, from, pose.origin, _level_mask())
	pose = _free_cam.transform()
	var _kept := game.spectate.manager.move_free(str(id), pose.origin, pose.basis)
	return pose

## The eye-view body, and no click notice while the mouse drives the view.
# hot-script: a visibility swap and one HUD flag a frame.
func _present_view_owner() -> void:
	_present_eye_view_body()
	_present_fade_near()
	if hud != null and mouse_drives_view():
		hud.drop_click_notice()

## How near a figure may come to the lens before the camera fade hides it: the player's own eye, then the death and chase cameras, where one a metre off filled a third of the frame.
const FADE_NEAR := 0.25
const SPECTATOR_FADE_NEAR := 1.0

## Set by what the camera on screen is. A replay draws through its own lens, which keeps [constant FADE_NEAR]: the player it kills stands close to it.
# hot-script: one node lookup and one float a frame.
func _set_fade_near(mode: int, replay: bool) -> void:
	if not is_instance_valid(_eye_fade):
		return
	var behind := mode == GSSpectatorView.Mode.DEATH_CAM or mode == GSSpectatorView.Mode.CHASE
	_eye_fade.near = SPECTATOR_FADE_NEAR if behind and not replay else FADE_NEAR

## Death and chase cameras fade near bodies out from further away than a living eye does.
# hot-script: one mode read and one fade distance a frame.
func _present_fade_near() -> void:
	# From a dead body's eyes the lens is where the player's was: only a figure right at it is hidden.
	var dead := _death_eyes == null and game.spectate.is_spectating(_spectate_key) and not player.is_alive()
	var mode: int = game.spectate.manager.view(_spectate_key, false).mode if dead else GSSpectatorView.Mode.FIRST_PERSON
	_set_fade_near(mode, dead and _in_replay_view())


## The camera of a player with no living body: a dead view left where the body fell would look at a wall from the floor.
# hot-script: client glue, spectate, camera and HUD calls, nothing to compute.
func _drive_spectator_camera() -> void:
	if game.spectate == null or player == null or player.camera == null:
		_stop_death_eyes()
		return

	var id := player.player_id
	if id != _spectate_id or not is_instance_valid(_eye_fade):
		_bind_spectate_key(id)
	var key := _spectate_key
	_present_view_owner()

	if _death_eyes != null and _drive_death_eyes():
		return

	# [b]A living body owns the view.[/b] The kill event lands up to a snapshot before the health that says dead; moving to
	# the death cam in that gap threw the view 0.8 m up and 90-120 degrees round (headless_hosted_view, one run in two).
	if not game.spectate.is_spectating(key) or player.is_alive():
		if hud != null:
			hud.roam_hint = ""
		FcWeaponDropWiring.update_panel(self, _held(FcBindings.USE), get_process_delta_time())
		if hud != null:
			# The world panel over a dropped weapon already says "Take ammo"; the HUD line would repeat it.
			var panel: Node3D = get_meta(&"pickup_view") if has_meta(&"pickup_view") else null
			hud.use_hint = "" if (panel != null and panel.visible) or _in_replay_view() else _pickup_hint()
		# Never off a replay: the kill view starts on the kill event, before the health that says dead, and taking the camera
		# back each frame showed the player's own gun over the killer's screen (footage-1217 seg3 #20).
		if not player.camera.current and not _in_replay_view():
			player.camera.current = true
		return

	# Dead and watching a replay: the live pickup panel must not stay up over the past.
	if has_meta(&"pickup_view") and (get_meta(&"pickup_view") as Node3D).visible:
		(get_meta(&"pickup_view") as Node3D).visible = false
		if hud != null:
			hud.use_hint = ""

	var roaming := game.spectate.is_roaming(key)
	if hud != null:
		# A replay (the kill view) is the killer's screen: the dead player's spectate key does nothing there.
		hud.roam_hint = "" if _in_replay_view() else roam_hint_for(roaming, game.spectate.can_roam(key))

	# The chase and death cameras are pulled out of the level by gs-spectate, given it.
	var manager := game.spectate.manager
	if manager != null and manager.camera_world == null:
		_bind_spectator_world(manager)

	var where := game.spectate.camera_for(key)

	if roaming:
		where = _fly_free_camera(id, where)
	else:
		_free_cam = null

	if where == Transform3D.IDENTITY:
		return

	player.camera.global_transform = where

## The camera on your own dead body's eyes, ahead of the living view: the kill lands before the health that says dead.
## False hands the camera back (over, respawned, or the kill view has it).
# hot-script: client glue, engine camera and node calls; the eye itself is GSSimDeathEyes.
func _drive_death_eyes() -> bool:
	if _in_replay_view() or not _death_eyes.running(player.is_alive()):
		_stop_death_eyes()
		return false
	player.camera.global_transform = _death_eyes.pose(_level_mask())
	if not player.camera.current:
		player.camera.current = true
	if player.weapons != null and player.weapons.view_model() != null:
		player.weapons.view_model().visible = false
	if hud != null:
		hud.roam_hint = ""
		hud.use_hint = ""
		hud.blood_dead = 1.0 if _death_eyes.headshot else 0.8
	return true

## The local player's id as gs-spectate's key, made when the id changes rather than five times a frame.
var _spectate_id: int = -1
var _spectate_key: String = ""
var _eye_fade: GSCameraFade

func _bind_spectate_key(id: int) -> void:
	_spectate_id = id
	_spectate_key = str(id)
	_eye_fade = player.camera.get_node_or_null(^"Fade") as GSCameraFade

## Points gs-spectate's chase and death cameras at the level's world, once.
func _bind_spectator_world(manager: GSSpectatorManager) -> void:
	manager.camera_world = player.camera.get_world_3d()
	manager.camera_mask = _level_mask()

func _present_frame_rest() -> void:
	_watch_projectiles()

	var t_spec := Time.get_ticks_usec()
	_drive_spectator_camera()
	FcFrameProbe.add(&"c_spectate", t_spec)
	_killcam_frame()
	_cover_shell_hud(_in_replay_view())

## What [method _cover_shell_hud] faded, with the alpha each had: instance id to alpha (an id, so a
## widget freed mid-replay is never a key).
var _faded_covers: Dictionary[int, float] = {}

## [b]The shell's HUD widgets (a map ballot, `gs_hud_cover`) are faded out while a replay is on screen.[/b] The kill view hides the game's own HUD
## through `hide_fn`, but a ballot is drawn by the client shell over the game, so it sat on top of the killer's view (seen in a real match). Its `visible` is the ballot's to set (every vote update shows it again), so the alpha is used; the vote still counts keys.
func _cover_shell_hud(replay: bool) -> void:
	if not replay:
		if not _faded_covers.is_empty():
			for id: int in _faded_covers:
				var was := instance_from_id(id) as CanvasItem
				if was != null:
					was.modulate.a = _faded_covers[id]
			_faded_covers.clear()
		return
	var tree := get_tree()  # perf-lint: allow singleton_lookup only during a replay, once a frame
	# Asked every frame of a replay; with no shell widget in the tree no group array is built.
	if not tree.has_group(&"gs_hud_cover"):
		return
	for node in tree.get_nodes_in_group(&"gs_hud_cover"):  # perf-lint: allow node_lookup only during a replay, behind has_group
		var item := node as CanvasItem
		if item != null and not _faded_covers.has(item.get_instance_id()):
			_faded_covers[item.get_instance_id()] = item.modulate.a
			item.modulate.a = 0.0

## Hands the local player this frame's view, this frame's mouse motion folded in, so a frame on
## which no tick ran still turns. See [member FcPlayer.view_now].
func _fold_look() -> void:
	if player == null:
		return
	if _sampler == null:
		player.view_now = null
		return
	player.view_now = _sampler.look_now()

## Hands the local player what is left of its prediction corrections, so the eye eases
## across one rather than jumping with it. See [member FcPlayer.drawn_offset].
func _fold_correction() -> void:
	if player == null:
		return
	player.drawn_offset = Vector3.ZERO
	if _offline or net == null or net.predictor == null or bridge == null:
		return
	var mine := bridge.behaviour_for(player.player_id)
	if mine != null and mine.identity != null and mine.identity.predicted:
		player.drawn_offset = net.predictor.visual_offset(mine.identity.net_id)

## Hands the local player how far through the clock's current tick this frame is, which a connected
## client's ticks are counted on. See [member FcPlayer.drawn_alpha].
func _fold_alpha() -> void:
	if player == null:
		return
	player.drawn_alpha = NAN
	if _offline or net == null or net.clock == null:
		return
	player.drawn_alpha = net.clock.render_alpha()

## The server's tag look (RULES) into [FcNameTagRules]'s statics; a handful of dictionary reads, every few frames.
# hot-script: a rules copy, every TAG_SYNC_FRAMES.
func _sync_tag_look() -> void:
	TagRules.enemy_bar_mode = int(game.rule("enemy_bar_mode"))
	TagRules.enemy_name_mode = int(game.rule("enemy_name_mode"))
	TagRules.hover_range = game.rule("hover_range")
	TagRules.hover_hold = game.rule("hover_hold")
	TagRules.hover_fade = game.rule("hover_fade")
	TagRules.team_offset_y = game.rule("team_bar_offset_y")
	TagRules.team_bar_width = game.rule("team_bar_width")
	TagRules.team_bar_height = game.rule("team_bar_height")
	TagRules.team_bar_style = int(game.rule("team_bar_style"))
	TagRules.show_team_names = game.rule("show_team_names") != 0.0
	TagRules.fade_start = game.rule("tag_fade_start")
	TagRules.fade_end = game.rule("tag_fade_end")
	TagRules.server_highlight = game.rule("teammate_highlight") != 0.0
	TagRules.server_through_walls = game.rule("teammate_walls") != 0.0


## Tells the name tags and health bars what this player picked, what the server allows and who is looking.
## The settings, the server's rules and the team colours change seldom: they are re-read every [code]TAG_SYNC_FRAMES[/code]
## frames (about 40 string lookups and an array walk each), while who is looking is read every frame.
const TAG_SYNC_FRAMES := 15
var _tag_sync_frame := -TAG_SYNC_FRAMES


func sync_name_tags(world_mask: int) -> void:
	var frame := Engine.get_process_frames()
	if frame - _tag_sync_frame >= TAG_SYNC_FRAMES or frame < _tag_sync_frame:
		_tag_sync_frame = frame
		_sync_tag_settings()
	TagRules.viewer_id = player.player_id if player != null else -1
	var shown := game.displayed_mode()
	var sided := shown != null and shown.is_team_mode() and not game.teams().is_empty()
	TagRules.viewer_team = game.team_of(TagRules.viewer_id) if sided and player != null else -1
	TagRules.occluder_mask = world_mask


## Seconds between two sweeps that keep a crowd's tags off each other (gs-ui's [code]GSTagDeclutter[/code]); the tags ease between them.
## On a [Timer], so a frame without a sweep runs no script for it.
const TAG_SWEEP_SEC := 0.1
## The gs-ui API level with the sweep and the size cap; an older one draws its tags as before.
const TAG_DECLUTTER_LEVEL := 44
var _tag_declutter: RefCounted = null


# hot-script: once a client, from the settings copy.
func _start_tag_sweep() -> void:
	if GSAddonApi.build_level("gs_ui") < TAG_DECLUTTER_LEVEL:
		return
	_tag_declutter = (load("res://addons/gs_ui/hud/gs_tag_declutter.gd") as GDScript).new()  # perf-lint: allow all once a client; by path, an older gs-ui has no such class
	var timer := Timer.new()  # perf-lint: allow all once a client
	timer.name = "TagSweep"
	timer.wait_time = TAG_SWEEP_SEC
	timer.autostart = true
	timer.timeout.connect(func() -> void: _sweep_tags(get_viewport().get_camera_3d()))  # perf-lint: allow all once a client
	add_child(timer)


## Of the tags that overlap on [param camera]'s screen only the first stays: an enemy's before a team-mate's, then the nearest.
# hot-script: every TAG_SWEEP_SEC.
func _sweep_tags(camera: Camera3D) -> void:
	if _tag_declutter == null or game == null:
		return
	_tag_declutter.set(&"enabled", TagRules.declutter)  # perf-lint: allow dynamic_call every TAG_SWEEP_SEC; an older gs-ui has no such class
	for p: FcPlayer in game.players():
		if p != player:
			_tag_declutter.call(&"add", p._health_tag)  # perf-lint: allow dynamic_call every TAG_SWEEP_SEC; an older gs-ui has no such class
	_tag_declutter.call(&"sweep", camera)  # perf-lint: allow dynamic_call every TAG_SWEEP_SEC; an older gs-ui has no such class


# hot-script: a settings copy, every TAG_SYNC_FRAMES.
func _sync_tag_settings() -> void:
	if _tag_declutter == null:
		_start_tag_sweep()
	var settings: Object = presentation.settings if presentation != null else null
	if settings != null:
		TagRules.client_names = maxi(TagRules.parse(settings.get_string(&"name_tags", "team_hover")), 0)
		TagRules.client_bars = maxi(TagRules.parse(settings.get_string(&"health_bars", "smart")), 0)
		TagRules.client_highlight = settings.get_bool(&"teammate_highlight", true)
		TagRules.client_through_walls = settings.get_bool(&"teammate_through_walls", true)
		TagRules.screen_scale_min = maxf(float(settings.get_float(&"nametag_min_scale", TagRules.screen_scale_min)), 0.0)
		TagRules.screen_scale_max = maxf(float(settings.get_float(&"nametag_max_scale", TagRules.screen_scale_max)), 0.0)
		(GSHealthTag as Script).set(&"screen_max", TagRules.screen_max())  # perf-lint: allow dynamic_call every TAG_SYNC_FRAMES; an older gs-ui has no such static
		if hud != null:
			hud.hint_mode = StringName(str(settings.get_string(&"hud_key_hints", "first")))
			hud.hint_seconds = float(settings.get_float(&"hud_key_hints_sec", 30.0))
			hud.set_radar_settings(settings)
		TagRules.enemy_colour = TagRules.enemy_colour_named(settings.get_string(&"enemy_tag_colour", "dark_red"))
		TagRules.bar_colour_mode = &"health" if settings.get_string(&"health_bar_colour", "team") == "health" else &"team"
	TagRules.server_names = int(game.rule("nametags"))
	TagRules.server_bars = int(game.rule("hpbars"))
	_sync_tag_look()


## How much of their own body the local player sees in first person (GSPlayerViewRules.BODY_*):
## the `first_person_body` setting, or the server's when it is "auto"; Fatal Contact's `fp_body` rule keeps at least the legs.
func own_body_mode() -> int:
	var picked := presentation.settings.get_string(&"first_person_body", "auto") if presentation != null and presentation.settings != null else "auto"
	# cl_legs (GSOwnBodySetting) is the client veto: off hides the body whatever the server or the choice says.
	if presentation != null and presentation.settings != null and not presentation.settings.get_bool(GSOwnBodySetting.KEY, GSOwnBodySetting.DEFAULT):
		return GSPlayerViewRules.BODY_OFF
	var mode := game.view_rules.own_body(OWN_BODY_CHOICES.find(StringName(picked)) - 1)
	return GSPlayerViewRules.BODY_LEGS if mode == GSPlayerViewRules.BODY_OFF and picked == "auto" and game.rule("fp_body") != 0.0 else mode

## Whether the camera shows somebody else's view (a spectator, a death or kill cam). The eye light is
## then not ours to switch: the watched player's own beam is drawn by the crowd from their head.
func _watching_other() -> bool:
	if player == null or game == null:
		return false
	return not player.is_alive() or (game.spectate != null and game.spectate.is_spectating(str(player.player_id)))

## The sound manager the flashlight clicks play through, or null before audio is up.
func _flash_audio_ref() -> GSNodeRef:
	if presentation == null or presentation.audio == null or not presentation.audio.is_inside_tree():
		return null
	return GSNodeRef.of_path(presentation.audio.get_path())

## Ticks the flashlight button is held: the game's rate once it exists, the default before.
func _flash_hold_ticks() -> int:
	return FcFlashlight.hold_ticks(game.tick_rate if game != null else FcGame.DEFAULT_TICK_RATE)


func _on_flash_switch(_want: bool) -> void:
	_flash_ticks = _flash_hold_ticks()
	_flash_msec = Time.get_ticks_msec()

## Where the eye's beam sits on the camera: ahead of the face, still inside the 0.3 m hull. Worn at the eye it lit
## the own body's head (drawn as a shadow only) from inside, and threw the player's own face shadow down the beam.
const EYE_BEAM_OFFSET := Vector3(0.0, 0.05, -0.2)

## What the eye's light is told, kept so a frame builds no dictionary ([method GSFlashlight.apply_state] only reads it).
const FLASH_ON := {"on": true}
const FLASH_OFF := {"on": false}

## [code]cl_native_flash_crowd 0[/code]: every player's switch is looked at every frame, and script places each beam.
static var flash_crowd_on: bool = FcFrameProbe.launch_value("cl_native_flash_crowd") != "0"

## The eye's light follows the server (but not for 0.4 s after our own switch, which shows at once); everyone else's beams follow theirs.
func _present_flashlights() -> void:
	if player == null or player.camera == null or game == null:
		return
	var cfg := game.flashlight_conf()
	if flash == null or not is_instance_valid(flash):
		flash = GSFlashlight.new()
		flash.name = "Flashlight"
		flash.config = cfg
		flash.handle_input = false
		flash.beam_offset = EYE_BEAM_OFFSET
		flash.authoritative = false
		flash.allowed = GSFlashlightRules.allowed_on(cfg, String(game.map.id if game.map != null else ""))
		flash.audio = _flash_audio_ref()
		if not flash.switch_requested.is_connected(_on_flash_switch):
			flash.switch_requested.connect(_on_flash_switch)
		player.camera.add_child(flash)
		if flash.beam != null:
			FcFlashlight.setup_eye_beam(flash.beam, player.OWN_SHADOW_LAYER, FcProjectileView.WORLD_LIGHT_MASK)
	if flash.get_parent() != player.camera:
		flash.reparent(player.camera, false)
	if _watching_other():
		_flash_ticks = 0
		flash.apply_state(FLASH_OFF)
	elif Time.get_ticks_msec() - _flash_msec > 400:
		flash.apply_state(FLASH_ON if player.flashlight and player.is_alive() else FLASH_OFF)
	if flash_crowd == null or not is_instance_valid(flash_crowd):
		flash_crowd = GSFlashlightCrowd.new()
		flash_crowd.name = "Flashlights"
		flash_crowd.config = cfg
		flash_crowd.audio = _flash_audio_ref()
		add_child(flash_crowd)
		_flash_lit_was.clear()
		_flash_looked.x = -1
	flash_crowd.set_viewer(camera_position())
	var look := Vector3i(FcPlayer.flash_revision, game._players.size(), player.player_id)
	if flash_crowd_on and FcPlayer.flash_hears_lives and look == _flash_looked:
		_place_lit_beams()
		return
	_flash_looked = look
	_look_at_beams()

## A frame on which nobody switched, died, came back, joined or left: the lit beams follow their players.
func _place_lit_beams() -> void:
	if _flash_ids.is_empty():
		for other in _flash_lit:
			flash_crowd.place(other.player_id, other.muzzle_position(), other.aim_direction())
		return
	var origins := PackedVector3Array()
	var aims := PackedVector3Array()
	for other in _flash_lit:
		origins.append(other.muzzle_position())
		aims.append(other.aim_direction())
	flash_crowd.call(&"place_beams", _flash_ids, origins, aims)  # perf-lint: allow dynamic_call gs-flashlight 2 API, one call a frame

func _look_at_beams() -> void:
	_flash_lit.clear()
	_flash_ids.clear()
	# Only a lit beam, a beam switching and a player's first sighting (told once, so their first switch clicks) cost
	# anything: an unlit body that stays unlit, which most of 32 are every frame, is two field reads and a lookup.
	var players := game.players()
	for other: FcPlayer in players:
		var key := other.player_id
		var lit: bool = other != player and other.flashlight and other.is_alive()
		if lit:
			_flash_lit.append(other)
		var known := _flash_lit_was.has(key)
		var was: bool = known and _flash_lit_was[key]
		if known and not lit and not was:
			continue
		if lit or was:
			# Placed before set_lit, so a switch click sounds where the beam is now.
			flash_crowd.place(key, other.muzzle_position(), other.aim_direction())
		if known and lit == was:
			continue
		flash_crowd.set_lit(key, lit)
		_flash_lit_was[key] = lit
		if lit:
			flash_crowd.place(key, other.muzzle_position(), other.aim_direction())
	# Every player drawn is in the table by now, so it is longer only when somebody left.
	if _flash_lit_was.size() > players.size():
		_forget_gone_beams(players)
	if flash_crowd_on and flash_crowd.has_method(&"beam_ids"):  # perf-lint: allow dynamic_call an older pin has none, once a switch
		_flash_seen.clear()
		for other in _flash_lit:
			_flash_seen.append(other.player_id)
		_flash_ids = flash_crowd.call(&"beam_ids", _flash_seen)  # perf-lint: allow dynamic_call gs-flashlight 2 API, once a switch

func _forget_gone_beams(players: Array[FcPlayer]) -> void:
	_flash_seen.clear()
	for other: FcPlayer in players:
		_flash_seen.append(other.player_id)
	flash_crowd.retain(_flash_seen)
	for key: Variant in _flash_lit_was.keys():
		if not _flash_seen.has(key):
			_flash_lit_was.erase(key)

## Settles the view along the wall over about a tenth of a second instead of snapping it.
func _ease_view_turn(delta: float) -> void:
	if _sampler == null or is_zero_approx(_view_turn_left):
		return
	var step := _view_turn_left if absf(_view_turn_left) < 0.1 else _view_turn_left * GSCameraSmoothing.blend(VIEW_TURN_HALF_LIFE, delta)
	_view_turn_left -= step
	_sampler.look_at_angles(_sampler.yaw + step, _sampler.pitch)

## Moves the aim by the change in the hit wobble since last frame, so the shots go where the sights wobble to; none at the hip.
func _apply_hit_wobble(now: float) -> void:
	if _sampler == null:
		return
	var target := _aim_break.wobble(now) if player.aim_held else Vector2.ZERO
	var step := target - _hit_wobble_applied
	_hit_wobble_applied = target
	if step != Vector2.ZERO:
		_sampler.look_at_angles(_sampler.yaw + step.x, _sampler.pitch + step.y)

## Sways the aim; dead, roaming, in a menu or watching a replay it does not.
# hot-script: wiring only; the sway and stun math are gs-sim's
func _apply_aim_sway(delta: float) -> void:
	var active := player != null and player.is_alive() and (mouse_drives_view() or _touch_on()) and not is_roaming() \
		and not (killcam != null and killcam.is_playing()) and not (killview != null and killview.is_active())
	_sway.frame(delta, game, player, _sampler, presentation.audio if presentation != null else null,
		active and _held(FcBindings.DASH), active)
	_apply_stun(delta, active)

## A close grenade's swim of the aim ([FcHurtSway.stun]).
# hot-script: one native call a frame (GSSimConcussion.step does the swim)
func _apply_stun(delta: float, active: bool) -> void:
	if _hurt_sway == null or _sampler == null:
		return
	var turn: Vector2 = _hurt_sway.stun.step(delta, active)
	if turn != Vector2.ZERO:
		_sampler.look_at_angles(_sampler.yaw + turn.x, _sampler.pitch + turn.y)

## Adds the frame's camera shake. gs-fx computes it; this is the only thing that applies it.
## Same rule as gs-spectate's camera: one implementation then serves the play rig, a
## spectator's and a headless suite, with no second code path to keep in step.
# hot-script: adds the offsets gs-fx and gs-weather worked out, once a frame
func _apply_shake() -> void:
	if player == null or player.camera == null or presentation == null:
		return
	# Handed to the player rather than written onto the camera. `FcPlayer.present` is
	# the one place the camera's transform is set -- it says so in its own comment -- and a
	# second writer would fight it every frame for the same value.
	var now := Time.get_ticks_msec() * 0.001
	var hit := _aim_break.shake(now)
	player.camera_offset = presentation.camera_shake() + player.camera.global_transform.basis * Vector3(0.0, hit.y, hit.z)
	if weather_view != null:
		player.camera_offset += player.camera.global_transform.basis * (weather_view.shake as Vector3)
	player.camera_roll = presentation.camera_roll() + deg_to_rad(hit.x)
	_apply_hit_wobble(now)

## Whether the local player is gs-net's idea of a predicted entity. Not the same question as "is it ours". `GSNetIdentity.is_predicted` also requires
## the authority to be SHARED and the owner peer id to match this manager's local one — and a client whose local peer id does not match what the server addressed it as gets
## an entity that is neither predicted nor interpolated, which nothing then moves.
func _is_predicted() -> bool:
	if bridge == null or player == null:
		return false

	var behaviour := bridge.behaviour_for(player.player_id)

	return behaviour != null \
		and behaviour.identity != null \
		and behaviour.identity.predicted


extends "fc_client_setup.gd"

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

## Starts a free camera where the spectator looked (the first frame of a roam).
# hot-script: hook gs-spectate's script object is made once per roam, not per frame.
func _new_free_cam(current: Transform3D) -> void:
	_free_cam = GSSpectatorFreeCam.new()
	_free_cam.rules = game.spectate_rules
	_free_cam.seed_from(current)

func _present_frame_rest() -> void:
	# The projectile layer's signals and the camera (`GSSimFcSpectator`).
	var t_spec := Time.get_ticks_usec()
	_spectator.frame(self)
	FcFrameProbe.add(&"c_spectate", t_spec)
	_spectator.killcam(self, GSMatch.State.MATCH_END)
	_cover_shell_hud(_spectator.replaying(self))

## What [method _cover_shell_hud] faded, with the alpha each had: instance id to alpha (an id, so a
## widget freed mid-replay is never a key).
var _faded_covers: Dictionary = {}

## [b]The shell's HUD widgets (a map ballot, `gs_hud_cover`) are faded out while a replay is on screen.[/b] The kill view hides the game's own HUD
## through `hide_fn`, but a ballot is drawn by the client shell over the game, so it sat on top of the killer's view (seen in a real match). Its `visible` is the ballot's to set (every vote update shows it again), so the alpha is used; the vote still counts keys.
func _cover_shell_hud(replay: bool) -> void:
	_client_frame.cover_shell_hud(self, _faded_covers, replay)

## Hands the local player this frame's view ([member FcPlayer.view_now]), its prediction correction and the clock's fraction.
# native-twin: GSSimFcView.look
func _fold_look() -> void:
	_view_native.call(&"look", self, 0.0)  # perf-lint: allow dynamic_call optional native class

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
	if _tag_declutter != null or GSAddonApi.build_level("gs_ui") < TAG_DECLUTTER_LEVEL:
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
	FcPlayer.tell_tag_rules()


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

## The eye's light follows the server (but not for 0.4 s after our own switch, which shows at once); everyone else's beams follow theirs.
# native-twin: GSSimFcView.flashlights
func _present_flashlights() -> void:
	_view_native.call(&"flashlights", self)  # perf-lint: allow dynamic_call optional native class


## Builds the light on the eye; gs-sim asks for it when there is none.
# hot-script: hook once a client
func _new_eye_light() -> void:
	var cfg := game.flashlight_conf()
	flash = GSFlashlight.new()
	flash.name = "Flashlight"
	flash.config = cfg
	flash.handle_input = false
	flash.beam_offset = EYE_BEAM_OFFSET
	flash.authoritative = false
	flash.allowed = GSFlashlightRules.allowed_on(cfg, String(game.map.id if game.map != null else ""))
	flash.audio = _flash_audio_ref()
	flash.switch_requested.connect(_on_flash_switch)
	player.camera.add_child(flash)
	if flash.beam != null:
		FcFlashlight.setup_eye_beam(flash.beam, player.OWN_SHADOW_LAYER, FcProjectileView.WORLD_LIGHT_MASK)


## Builds the other players' beams; gs-sim asks for them when there are none.
# hot-script: hook once a client
func _new_flash_crowd() -> void:
	flash_crowd = GSFlashlightCrowd.new()
	flash_crowd.name = "Flashlights"
	flash_crowd.config = game.flashlight_conf()
	flash_crowd.audio = _flash_audio_ref()
	add_child(flash_crowd)
	_flash_lit_was.clear()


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


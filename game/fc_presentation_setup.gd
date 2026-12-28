extends "fc_presentation_blast_sound.gd"

const PackGuns := preload("res://addons/fc_weapons/content/aw_pack_guns.gd")
const FcPaths := preload("fc_paths.gd")
const FcAmbience := preload("fc_ambience.gd")
const FcBindings := preload("fc_bindings.gd")
const FcFxCatalogue := preload("fc_fx_catalogue.gd")
const FcNameTagRules := preload("fc_name_tag_rules.gd")
const FcTeamBodies := preload("fc_team_bodies.gd")
const FcRadarRules := preload("fc_radar_rules.gd")
const FcFittings := preload("fc_fittings.gd")


const SCHEMA_VERSION := 1


## Where the player's settings live; only [method use_scratch_settings] moves it.
const PLAYER_SETTINGS := "user://arena_settings"


## The directory the next [FcPresentation] stores its settings in.
static var settings_directory: String = PLAYER_SETTINGS


const SOUND_DIR := "res://audio"

## Degrees of view per unit of mouse motion at a sensitivity of 1.
const DEGREES_PER_COUNT := 0.022


## Where the four effect scenes are. Rebased once: [method FcPaths.rebase] is idempotent,
## so the second call this line made changed nothing either way.
static var FX_DIR := FcPaths.rebase("res://scenes/fx")


## Every key a player can move: the InputMap, the settings document, the menu's Controls
## page and its help screen read this one table. See [FcBindings].
var bindings: GSMenuBindings = FcBindings.make()


## The connection overlay (`net_stat` at the console). See [method GSMenuNetStat.follow].
var net_stat: GSMenuNetStat = null


## Splinters, shards and the crack of whatever breaks; the panes and map props call `burst`.
var break_fx: GSFxBreak = null
## The client's own console source ([method _local_commands]), so the offline client can add
## what only a solo game has: the bot settings, which a server's console holds otherwise.
var local_console: GSConsoleLocal = null


## What the look settings are written onto: the tunables the client's sampler reads.
## See [method bind_look].
var _look: GSFpsTunables = null


## The HUD's crosshair, and the arm length it was built with. See [method bind_crosshair].
var _crosshair: GSCrosshair = null
var _crosshair_length: float = 0.0


func setup() -> GSResult:
	var settled := _build_settings()
	if not settled.ok:
		return settled
	FcLoadTimeline.mark("presentation: settings")
	var heard := _build_audio()
	if not heard.ok:
		return heard
	FcLoadTimeline.mark("presentation: audio")
	var drawn := _build_fx()
	if not drawn.ok:
		return drawn
	FcLoadTimeline.mark("presentation: fx")
	# cl_fx_pool_idle: one shot fx pool per player, so trim each one's idle meshes.
	_addon_static(GSFxMeshPool, &"max_idle", 0, fx_pool_idle)
	preload("fc_render_cvars.gd").apply()
	_build_chat()
	net_stat = GSMenuNetStat.follow(self, settings)
	FcLoadTimeline.mark("presentation: chat")

	# Every value pushed once, after everything exists.
	apply_all()
	FcLoadTimeline.mark("presentation: applied")
	return GSResult.success(null)


## Pushes every current setting at whatever reads it.
func apply_all() -> void:
	for key in settings.schema.keys():
		_on_setting_changed(key, settings.get_value(key), &"applied")


static func schema(web: bool = OS.has_feature("web")) -> GSSettingsSchema:
	var s := GSSettingsSchema.new()
	s.version = SCHEMA_VERSION

	s.add(GSSettingsDef.number(&"master_volume", 0.8, 0.0, 1.0, &"audio"))
	s.add(GSSettingsDef.number(&"sfx_volume", 1.0, 0.0, 1.0, &"audio"))
	s.add(GSSettingsDef.number(&"voice_volume", 1.0, 0.0, 1.0, &"audio"))
	GSGameClient.declare_slide_setting(s)
	s.add(GSSettingsDef.boolean(&"push_to_talk", true, &"audio"))
	s.add(GSSettingsDef.choice(&"first_person_body", &"auto", [&"auto", &"off", &"legs", &"body"], &"video").with_description("Your own body when you look down: the server's choice (mp_fp_body), none, legs and feet, or the whole body."))
	var legs_def: Variant = GSOwnBodySetting.def()
	if legs_def != null:
		s.add(legs_def)
	FcNameTagRules.declare_settings(s)
	for line: StringName in FcAnnouncer.LINES:
		s.add(GSSettingsDef.integer(FcAnnouncer.setting_key(line), int((FcAnnouncer.LINES[line] as Array)[0]), 0, 1000, &"audio").with_description("Announcer line \"%s\": the kills or streak that earns it (event lines: 1 on). 0 turns it off." % String(line).replace("_", " ")))
	s.add(GSSettingsDef.number(&"announce_gap", 0.35, 0.0, 10.0, &"audio").with_description("Seconds of silence after an announcer line; lines never overlap."))
	s.add(GSSettingsDef.number(&"announce_stale", 3.0, 0.0, 60.0, &"audio").with_description("A waiting announcer line older than this is dropped; 0 never drops."))
	s.add(GSSettingsDef.boolean(&"ambient", true, &"audio").with_description("Quiet sounds under the map."))
	s.add(GSSettingsDef.number(&"ambient_volume", 1.0, 0.0, 1.0, &"audio"))

	# ACCOUNT scope: sensitivity is about the person's hand, not about this machine and
	# not about this game. A player who has found their number should never type it twice.
	s.add(GSSettingsDef.number(&"sensitivity", 2.5, 0.05, 20.0, &"controls").with_scope(
		GSSettingsDef.Scope.ACCOUNT
	))
	s.add(GSSettingsDef.boolean(&"invert_pitch", false, &"controls").with_scope(
		GSSettingsDef.Scope.ACCOUNT
	))
	# Hold the Aim key (right mouse) to aim down the sights (and look through a scope), or
	# to bash with the weapon as the pack's alt-fire does. Aiming by default; the Bash key
	# (X) bashes either way.
	s.add(GSSettingsDef.boolean(&"right_mouse_aims", true, &"controls").with_scope(
		GSSettingsDef.Scope.ACCOUNT
	).with_description("Off: right mouse bashes with the weapon instead of aiming."))
	s.add(GSSettingsDef.choice(
		&"crosshair",
		&"cross",
		[&"dot", &"cross", &"circle", &"none"] as Array[StringName],
		&"controls"
	).with_scope(GSSettingsDef.Scope.ACCOUNT))

	# SERVER_CLAMPED, and this is the whole reason that scope exists.
	s.add(GSSettingsDef.integer(&"field_of_view", 100, 70, 120, &"video").with_scope(
		GSSettingsDef.Scope.SERVER_CLAMPED
	))
	s.add(GSSettingsDef.boolean(&"view_model", true, &"video").with_scope(
		GSSettingsDef.Scope.SERVER_CLAMPED
	))

	s.add(GSSettingsDef.integer(&"fx_quality", 3, 0, 3, &"video").with_description(
		"A lower tier is missing the most expensive effects, not running all of them badly."
	))

	s.add(GSSettingsDef.boolean(&"gore", true, &"video").with_description(
		"Blood when a player dies, and on the wall behind a body you hit. Bullet holes stay on either way."
	))

	GSMenuStock.declare_suggested_maps(s)
	_add_chat_and_comfort(s)

	# One binding setting per key in the table. The two chat keys are declared above with
	# their ACCOUNT scope, which the table leaves alone.
	FcBindings.make().add_to_schema(s)

	# gs-menu's stock video and interface settings: the window, V-Sync, the frame cap, render
	# scale, the theme, the frame-rate counter and net_stat. Keys already declared above keep this
	# game's default (a field of view of 100, horizontal at 4:3).
	var out := GSMenuStock.declare(s, [GSMenuStock.GROUP_VIDEO, GSMenuStock.GROUP_INTERFACE] as Array[StringName])
	if web:
		_default_web_textures(out)
	return out


## A new web player starts on Medium textures, so High is not downloaded unasked. Only where gs-settings can keep a saved
## choice (`follow_default`, level 4); an older one would move a saved High down with the default.
static func _default_web_textures(s: GSSettingsSchema) -> void:
	var def := s.find(&"texture_quality")
	if def != null and &"follow_default" in def:
		def.default_value = 1
		def.set(&"follow_default", false)


## No viewport mip bias for Low and Medium: the texture tier already sets the size, and the bias blurs the held gun on top.
## `--render-texture-blur` still wins, read by [code]load_layers[/code] after this.
static func keep_textures_sharp(quality: Node, store: Object) -> void:
	if quality == null or not quality.has_method(&"apply_config"):
		return
	var cfg: Object = (load("res://addons/gs_fx/core/gs_fx_render_config.gd") as GDScript).new()
	if not &"texture_blur" in cfg:
		return
	cfg.set(&"texture_blur", 0.0)
	quality.call(&"apply_config", cfg)
	quality.call(&"apply_settings", store)


## Chat, accessibility, camera motion, HUD inset and the solo bots, split from [method schema] for length.
static func _add_chat_and_comfort(s: GSSettingsSchema) -> void:
	# Chat. ACCOUNT scope for all three: which key opens chat and whether a player wants
	# the box at all is about the person, not about this machine and not about this game.
	s.add(GSSettingsDef.choice(
		&"chat_window",
		&"auto",
		[&"auto", &"on", &"off"] as Array[StringName],
		&"chat"
	).with_scope(GSSettingsDef.Scope.ACCOUNT).with_description(
		"auto hides the box on a server that is already carrying chat somewhere the "
		+ "player can see it; on always draws it; off never does."
	))
	s.add(GSSettingsDef.binding(&"chat_open_key", "Y", &"chat").with_scope(
		GSSettingsDef.Scope.ACCOUNT
	))
	s.add(GSSettingsDef.binding(&"chat_team_key", "U", &"chat").with_scope(
		GSSettingsDef.Scope.ACCOUNT
	))

	s.add(GSSettingsDef.number(&"shake_scale", 1.0, 0.0, 2.0, &"accessibility")
		.with_description("Zero turns camera shake off entirely."))
	s.add(GSSettingsDef.boolean(&"allow_flashes", true, &"accessibility")
		.with_description("Off draws no full-screen flashes at all."))
	s.add(GSSettingsDef.boolean(&"penetration_decals", true, &"video")
		.with_description("Bullet marks on both faces of a wall a shot passed through, and where it ricocheted."))
	s.add(GSSettingsDef.boolean(&"reduce_motion", false, &"accessibility").with_scope(GSSettingsDef.Scope.ACCOUNT)
		.with_description("The end-of-match announcement appears at once, with nothing sliding, rising or bursting."))

	# Camera motion, each 0 (off) to 2, 1 being the game's pick (`FcPlayer.camera_motion_picks`).
	# ACCOUNT, like the sensitivity: whether motion makes somebody sick is about the person, not
	# the machine. One each, because a player who cannot take the roll may still want the dip.
	for key: StringName in CAMERA_MOTION_KEYS:
		s.add(GSSettingsDef.number(key, 1.0, 0.0, 2.0, &"accessibility", 0.05).with_scope(
			GSSettingsDef.Scope.ACCOUNT
		).with_description(CAMERA_MOTION_KEYS[key]))

	# How far the camera moves off a wall you run along, in metres (`FcPlayer.WALL_RUN_EYE_SHIFT_M`
	# is the default); the Wall-run lean slider scales it. 0 keeps the eye where it was.
	s.add(GSSettingsDef.number(&"wall_run_eye_shift_m", 0.55, 0.0, 1.5, &"accessibility", 0.05).with_scope(
		GSSettingsDef.Scope.ACCOUNT
	).with_description("Metres the view moves away from a wall you run along, so the wall does not fill it."))

	# How far the HUD sits in from the edge of the screen, for a television's overscan or a
	# phone's notch. DEVICE: it is about this screen. Applied live by `FcClient`.
	s.add(GSSettingsDef.integer(&"hud_safe_area", 16, 0, 120, &"hud")
		.with_description("Pixels between the HUD and the edge of the screen."))

	FcRadarRules.declare_settings(s)

	# The carried weapons: a horizontal row of rendered models, or the vertical stack of silhouettes.
	s.add(GSSettingsDef.choice(&"hud_slot_layout", &"row", [&"row", &"stack"], &"hud")
		.with_description("The weapons you carry, bottom right: a horizontal row, or a vertical list."))

	# The key list at the left: shown for the first seconds after the first spawn, always, or never.
	s.add(GSSettingsDef.choice(&"hud_key_hints", &"first", [&"first", &"always", &"off"], &"hud")
		.with_description("The key list at the left of the screen: for the first seconds of the match, all the time, or hidden (the Help page lists the keys)."))
	s.add(GSSettingsDef.integer(&"hud_key_hints_sec", 30, 0, 3600, &"hud")
		.with_description("Seconds the key list stays after your first spawn when it shows for the first seconds. 0 keeps it up."))

	# How well the bots of a solo match play, saved with the player's other settings; the menu's
	# General page has it, and `FcClient._bind_bot_console` applies it to `GSBotSettings`.
	s.add(GSSettingsDef.choice(
		&"solo_bot_difficulty",
		&"medium",
		[&"easy", &"medium", &"hard", &"nightmare"] as Array[StringName],
		&"gameplay"
	).with_description("How well the bots play in a solo match. A server sets its own."))

	# A pick in Solo fetches only that map's pack; this fetches every published map's pack up front (FcMapPredownload.run).
	s.add(GSSettingsDef.boolean(&"predownload_maps", false, &"gameplay")
		.with_description("Download every published map's pack now, instead of each one when you pick it in solo."))

	# LOCAL ONLY: the player's own Source game (TF2) folder, read for the stock textures a dropped `<map>_orig` pack lacks
	# (FcSourceInstall caches them; they never ship). Empty: the usual Steam folders. `source_game_path <folder>` sets it
	# too, and General > Local maps has a field.
	s.add(GSSettingsDef.text(&"source_game_path", "", &"gameplay")
		.with_description("Your own Source game (TF2) install folder, for the stock textures of a dropped _orig map. Empty: look in Steam's usual folders."))
	# The attachments picked on each weapon (FcFittings), saved with the account like the loadout.
	var fittings := GSSettingsDef.text(FcFittings.SETTING, "", &"gameplay").with_scope(GSSettingsDef.Scope.ACCOUNT)
	fittings.max_length = FcFittings.MAX_TEXT
	s.add(fittings)


## The camera motion settings, in [method FcPlayer.set_camera_motion_scales]' order, with
## what each moves.
const CAMERA_MOTION_KEYS := {
	&"camera_landing_dip": "How far the view dips when you land from a height. All the way left is off.",
	&"camera_strafe_roll": "How far the view leans into a strafe or a slide. All the way left is off.",
	&"camera_wall_lean": "How far the view leans away from a wall you run along. All the way left is off.",
	&"camera_speed_fov": "How much the view widens when you go faster than a run. All the way left is off.",
}


func _build_settings() -> GSResult:
	settings = GSSettingsManager.new()
	settings.name = "Settings"
	settings.schema = schema()
	settings.local_store = GSSettingsStoreFile.new(settings_directory)
	settings.app_namespace = &"game_fatal_contact"
	settings.shared_namespace = &"tmc_account"
	add_child(settings)

	var res := settings.setup()
	if not res.ok:
		return res.wrap("Fatal Contact's settings")
	settings.changed.connect(_on_setting_changed)
	# The video setting's texture quality caps the map art the next map loads (512 / 1024 / 2048 / unlimited).
	GSMapTextureTier.follow(settings)
	# Common props above 1k come from the shared tier packs, when the player has them (nothing is downloaded by default).
	# Set by name so an older gs-map ignores it.
	(load("res://addons/gs_map/store/gs_map_store.gd") as Script).set("tier_pack", {"id": "gamemann/common-props-{tier}", "version": "1.0.1", "group": "game-fatal-contact"})
	return GSResult.success(null)


## Push to talk or an open microphone, on this player's voice (published by the client's
## extras as `gs_voice_client`). Also when the voice is published after the settings
## loaded, or a saved open microphone would wait for the switch to be touched.
func _apply_push_to_talk() -> void:
	var voice := GSRegistry.get_service(&"gs_voice_client")
	if voice != null and voice.has_method(&"set_open_mic") and settings != null:
		voice.call(&"set_open_mic", not settings.get_bool(&"push_to_talk", true))
	var bus := GSRegistry.signals()
	if not bus.service_registered.is_connected(_on_service_registered):
		bus.service_registered.connect(_on_service_registered)


func _on_service_registered(service: StringName, _instance: Object) -> void:
	if service == &"gs_voice_client":
		_apply_push_to_talk()


func _on_setting_changed(key: StringName, value: Variant, _why: StringName) -> void:
	if String(key).begins_with("announce_"):
		announcer.apply_settings(settings)
		return
	match key:
		&"master_volume":
			audio.mixer.master = float(value)
			audio.mixer.apply_to_buses()
		&"sfx_volume":
			audio.mixer.sfx = float(value)
			audio.mixer.apply_to_buses()
		&"voice_volume":
			audio.mixer.voice = float(value)
		&"push_to_talk":
			_apply_push_to_talk()
			audio.mixer.apply_to_buses()
		&"shake_scale":
			fx.config.shake_scale = float(value)
		&"allow_flashes":
			fx.config.allow_flashes = bool(value)
		&"penetration_decals":
			fx.config.penetration_decals = bool(value)
		&"fx_quality":
			fx.config.quality = int(value)
			AwShotFx.smoke_quality = int(value)
		&"texture_quality", &"mip_bias":
			FcTeamBodies.follow_texture_quality(settings)
		&"chat_window":
			_apply_chat_visibility()
		&"chat_open_key":
			_bind_chat(chat_window.open_action if chat_window != null else &"", str(value))
		&"chat_team_key":
			_bind_chat(chat_window.team_action if chat_window != null else &"", str(value))
		&"sensitivity", &"invert_pitch":
			_apply_look()
		&"camera_landing_dip", &"camera_strafe_roll", &"camera_wall_lean", &"camera_speed_fov", &"wall_run_eye_shift_m":
			_apply_camera_motion()
		&"crosshair":
			_apply_crosshair()
		_:
			# A key binding (`bind_forward`, `bind_dash`, ...) onto the InputMap. The chat
			# keys are answered above, so an empty one keeps its key rather than going back
			# to the default.
			var _bound := bindings.apply_setting(key, value)


func _apply_look() -> void:
	if _look == null or settings == null:
		return

	_look.mouse_sensitivity = look_degrees_per_count(settings.get_float(&"sensitivity", 2.5))
	_look.invert_look_y = settings.get_bool(&"invert_pitch", false)


## Points the camera motion settings at [param player]'s camera, and applies them. Called by
## the client when it adopts a player, like [method bind_look], and for the same reason: a
## setting nobody applies is a slider that moves nothing.
func bind_camera_motion(player: Node) -> void:
	_camera_player = player
	_hear_local_gear()
	_apply_camera_motion()


func _apply_camera_motion() -> void:
	if settings == null or _camera_player == null or not is_instance_valid(_camera_player):
		return
	_camera_player.wall_run_eye_shift_m = settings.get_float(&"wall_run_eye_shift_m", 0.55)
	_camera_player.set_camera_motion_scales(
		settings.get_float(&"camera_landing_dip", 1.0),
		settings.get_float(&"camera_strafe_roll", 1.0),
		settings.get_float(&"camera_wall_lean", 1.0),
		settings.get_float(&"camera_speed_fov", 1.0)
	)


## A sensitivity setting as degrees per unit of mouse motion. See [constant DEGREES_PER_COUNT].
static func look_degrees_per_count(sensitivity: float) -> float:
	return maxf(sensitivity, 0.0) * DEGREES_PER_COUNT


## Hands the crosshair setting a crosshair to shape, and shapes it. Like [method bind_look], and for
## the same reason: the `crosshair` choice was on the settings screen and nothing drew anything
## differently for any of its four answers.
func bind_crosshair(crosshair: GSCrosshair) -> void:
	_crosshair = crosshair
	_crosshair_length = crosshair.length if crosshair != null else 0.0
	_apply_crosshair()


func _apply_crosshair() -> void:
	if _crosshair == null or settings == null:
		return

	var style := StringName(settings.get_string(&"crosshair", "cross"))

	# `suppressed` rather than `visible`: gs-ui keeps a suppressed crosshair measuring its
	# spread, so nothing that reads the gap stops working because a player hid the lines.
	_crosshair.suppressed = style == &"none"
	_crosshair.centre_dot = true

	# **`circle` draws the cross**, because `GSCrosshair` has no ring to draw and a setting that
	# drew nothing at all would be worse than one that draws the default.
	_crosshair.length = 0.0 if style == &"dot" else _crosshair_length
	_crosshair.queue_redraw()


func _build_audio() -> GSResult:
	audio = FcAudioManager.new()
	audio.name = "Audio"
	audio.catalogue = sound_catalogue()
	announcer.apply_settings(settings)
	audio.mixer = GSAudioMixer.new()
	audio.mixer.master = settings.get_float(&"master_volume", 0.8)
	audio.mixer.sfx = settings.get_float(&"sfx_volume", 1.0)
	audio.mixer.voice = settings.get_float(&"voice_volume", 1.0)
	# A firefight is the busiest this game gets and thirty-two is what it needs; past
	# that the pool is holding sounds nobody can pick out of the mix.
	audio.voices = 32
	# Measured toward the family's -17 LUFS (gs-audio docs/loudness.md) with the local player
	# driven by tools/loudness_pilot.gd (walking, turning off walls, firing bursts): at 4.0 a 40 s
	# round read -19.5 LUFS, at 7.5 three rounds read -16.8, -17.6 and -17.2.
	audio.loudness_trim_db = 7.5
	add_child(audio)

	var res := audio.setup()
	if not res.ok:
		return res.wrap("Fatal Contact's audio")
	FcLoadTimeline.mark("audio: manager")

	steps = GSAudioFootsteps.new()
	steps.name = "Footsteps"
	steps.manager = audio
	# The loudest stock step carries 32 m, and no rule here reads a step: a body past
	# earshot costs no ground ray per tick (32 players made 31 of them).
	steps.hear_distance = 36.0
	# A body not followed yet is heard in light kit ([method _follow_gear] names the rest).
	steps.default_gear = &"light"
	add_child(steps)
	ambience = GSAudioAmbience.new()
	ambience.name = "Ambience"
	ambience.manager = audio
	ambience.fallback_bed = &"amb_industrial"
	add_child(ambience)
	shot_enclosure = GSAudioEnclosure.new()
	shot_enclosure.name = "ShotEnclosure"
	add_child(shot_enclosure)
	shots = GSShotPlayer.new()
	shots.name = "Shots"
	shots.manager = audio
	shots.enclosure = shot_enclosure
	add_child(shots)
	# Every stock class, not only the local weapons': other players' guns play through this one player
	# (`remote_shot`), so none of them builds a manager, a player and thirteen registrations (40 ms) on its first shot.
	_shot_queue = shot_queue()
	var sliced := slices_shots()
	if not sliced:
		_register_shots(-1)
	ambient = GSAmbienceDirector.new()
	ambient.name = "Ambient"
	ambient.manager = audio
	ambient.default_mood = &"open_air"
	ambient.prefix_moods = AMBIENT_PREFIXES
	ambient.rules = FcAmbience.make_rules()
	ambient.beds = ambience
	add_child(ambient)
	FcLoadTimeline.mark("audio: shots queued" if sliced else "audio: shots registered")
	var _moods := ambient.setup()
	ambient.follow_settings(settings)
	if ambient.has_moods():
		ambient.on_map(&"")
	else:
		ambience.set_map_bed(bed_for(&""))

	FcLoadTimeline.mark("audio: ambience")
	if sliced:
		# The bake reads the catalogue the shots fill, so it starts once the last one is in ([method _shot_slice]).
		_bake_hold(true)
	else:
		_start_bake()
	return GSResult.success(null)


## Metres at full level for other players' shots (near layers, far set) and where they end. gs-audio's 10, 45 and 600
## left a rifle across the map a few dB under your own.
const OTHERS_NEAR_UNIT := 9.0
const OTHERS_FAR_UNIT := 30.0
const OTHERS_MAX_METRES := 500.0


## [param shot] is one of [member shots]', which play other players' guns only (your own is the weapon rig's
## `AwShotFx`): it falls off sooner, and it does not take the manager's `loudness_trim_db`, which your own gun never had.
func _hush_others(shot: GSShotDef) -> void:
	shot.gain_db -= audio.loudness_trim_db
	if shot.max_distance <= 100.0:
		return  # a swing or a throw
	shot.near_unit_size = OTHERS_NEAR_UNIT
	shot.far_unit_size = OTHERS_FAR_UNIT
	shot.max_distance = OTHERS_MAX_METRES


## A modern or delivered gun's layers are registered at its first report: all of them at load would be a decode
## queue for guns nobody holds.
func register_late(id: StringName) -> void:
	if shots == null or audio == null or shots.has_shot(AwShotLayers.gun_shot_id(id)):
		return
	var gun := AwShotLayers.gun_of(id)
	# Called by name: an older fc-weapons has no such function, and naming it would not compile there.
	var layers: Object = AwShotLayers
	if GSAddonApi.build_level("fc_weapons") < 108 or not layers.call(&"registers_late", gun):
		return
	var shot := AwShotLayers.gun_shot(gun) as GSShotDef
	if shot == null:
		return
	_hush_others(shot)
	var _registered := shots.register(shot)
	if shots.has_method(&"warm_shot"):
		var _queued: Variant = shots.call(&"warm_shot", shot)


func _remote_shot(id: StringName, kind: StringName, at: Vector3) -> bool:
	if kind == GSWeaponOutcome.KIND_SHOT:
		register_late(id)
	return super(id, kind, at)


## Each stock shot class and each gun's own layers, in registration order, as [code][kind, key][/code] pairs for
## [method _register_shots].
static func shot_queue() -> Array:
	var out: Array = []
	for weapon_class: Variant in AwShotLayers.STOCK_CLASSES:
		out.append([&"stock", weapon_class])
	for gun: StringName in AwWeaponPack.SOUND_CLASSES:
		out.append([&"gun", gun])
	for gun: StringName in PackGuns.dirs:
		if not AwWeaponPack.SOUND_CLASSES.has(gun):
			out.append([&"gun", gun])
	return out


## Registering every shot class was one 372 ms step of the presentation's setup frame on dm_box: in a client that
## draws, the classes register a slice a frame under the cover instead, which holds until they and the heard stand-ins
## are in. `cl_slice_shots 0` (launch argument or URL query) registers them all in setup, as before.
func slices_shots() -> bool:
	return client != null and is_inside_tree() and not GSPlatform.is_headless() \
		and FcFrameProbe.launch_value("cl_slice_shots") != "0"


## Registers queued shot classes until [param budget_msec] is spent (all of them when negative); one class is never
## split, so a slice overruns by at most one.
func _register_shots(budget_msec: int) -> void:
	var until := Time.get_ticks_msec() + budget_msec
	while not _shot_queue.is_empty() and (budget_msec < 0 or Time.get_ticks_msec() < until):
		var item: Array = _shot_queue.pop_front()
		var shot: GSShotDef = null
		if item[0] == &"stock":
			shot = GSAudioShotStock.shot(item[1])
		else:
			shot = AwShotLayers.gun_shot(item[1]) as GSShotDef
		if shot != null and shots != null:
			_hush_others(shot)
			var _registered := shots.register(shot)
			if slices_shots() and shots.has_method(&"warm_shot"):  # gs_audio 25
				var _queued: Variant = shots.call(&"warm_shot", shot)  # decoded a few ms a frame, not at the first remote_shot


## One frame's slice of [method _register_shots]; after the last class the bake starts, and the cover is let go
## at once if nothing heard is left to bake.
func _shot_slice() -> void:
	var gate: Object = client.get(&"gate") if client != null else null
	var budget := int(gate.call(&"slice_msec", BAKE_BUDGET_MSEC)) if gate != null and gate.has_method(&"slice_msec") else BAKE_BUDGET_MSEC
	_register_shots(budget)
	if not _shot_queue.is_empty():
		return
	FcLoadTimeline.mark("audio: shots registered")
	_start_bake()
	if _bake_ids.size() <= _bake_shadowed:
		_bake_hold(false)


# Only on a real sink, and only after setup: a headless server has nothing to bake for.
# Baked a few recipes a frame under the cover: all at once it is a 0.7 s frame here and
# several seconds in a browser.
func _start_bake() -> void:
	var godot_sink := audio.sink as GSAudioSinkGodot
	if godot_sink == null:
		return
	godot_sink.bank = {}
	_bake_recipes = sound_recipes()
	var order := bake_order(audio.catalogue, _bake_recipes)
	_bake_ids = order.ids
	_bake_shadowed = int(order.shadowed)
	if _bake_ids.size() > _bake_shadowed:
		_bake_hold(true)
	GSLog.info(
		CHANNEL,
		# `missing` is what is heard as a stand-in; `behind_files` only bake a fallback the sink never plays while the file is there.
		"synthesised stand-ins baked (heard only for missing ids; the rest sit behind their files)",
		{"ids": _bake_ids.size(), "missing": _bake_ids.size() - _bake_shadowed, "behind_files": _bake_shadowed, "dir": FcPaths.rebase(SOUND_DIR)}
	)


static func fx_catalogue() -> GSFxCatalogue:
	return FcFxCatalogue.make(FX_DIR, EXPLOSION)


func _build_fx() -> GSResult:
	fx = GSFxManager.new()
	fx.name = "Fx"
	fx.catalogue = fx_catalogue()
	fx.config = GSFxConfig.new()
	fx.config.quality = settings.get_int(&"fx_quality", 3)
	AwShotFx.smoke_quality = fx.config.quality
	fx.config.shake_scale = settings.get_float(&"shake_scale", 1.0)
	fx.config.allow_flashes = settings.get_bool(&"allow_flashes", true)
	fx.config.max_decals = 192
	fx.config.penetration_decals = settings.get_bool(&"penetration_decals", true)
	# `cl_decal_pool 0` (launch argument or URL query): every bullet hole instanced and freed, the path before gs-fx 15.
	if FcFrameProbe.launch_value("cl_decal_pool") == "0" and &"decal_pool" in fx.config:
		fx.config.set(&"decal_pool", false)
	add_child(fx)

	var res := fx.setup()
	if not res.ok:
		return res.wrap("Fatal Contact's effects")

	blood = FcBlood.new()
	add_child(blood)
	blood.follow(settings)

	parachutes = FcParachuteView.new()
	parachutes.name = "Parachutes"
	parachutes.presentation = self
	add_child(parachutes)

	break_fx = GSFxBreak.new()
	add_child(break_fx)
	break_fx.add_to_group(&"fc_break_fx")
	break_fx.follow(settings)

	# [b]Said out loud, because a missing scene is otherwise a DEBUG line.[/b] Once all
	# four scenes this catalogue names were missing and every muzzle flash, spark, hole and gib in
	# this game was refused for it, with no suite noticing.
	var missing := fx.catalogue.missing_scenes()
	if not missing.is_empty():
		GSLog.warn(CHANNEL, "effect scenes missing; those effects will not draw", {
			"paths": ", ".join(missing),
		})
	return GSResult.success(null)


## gs-console's kit: `help`, `clear`, `settings`, every setting by its own name, the in-process
## server's console, and the panel on layer 128, registered with [param menu]. This game adds its
## own four.
func build_console(menu: Object = null) -> GSResult:
	console = GSConsoleKit.build(self, settings, menu)

	var server_sources := console.sources().slice(1)
	for s in server_sources:
		console.remove_source(s)
	local_console = _local_commands()
	console.add_source(local_console)
	for s in server_sources:
		console.add_source(s)

	console_panel = get_node_or_null(^"ConsoleLayer/ConsolePanel") as GSConsolePanel
	return GSResult.success(null)


## The listener's roof, once a frame: under one the ambience crosses to its indoor mood.
func follow_roof(delta: float, eye: Vector3, space: PhysicsDirectSpaceState3D, world_mask: int) -> void:
	if shot_enclosure != null:
		shot_enclosure.mask = world_mask
		shot_enclosure.step(delta, eye, space)
	shot_roof.mask = world_mask
	var _changed := shot_roof.step(delta, eye, space)
	if ambient != null:
		ambient.follow_roof(delta, eye, space, world_mask)

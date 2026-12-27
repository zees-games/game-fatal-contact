extends "fc_presentation_fields.gd"

const FcScopePrefs := preload("fc_scope_prefs.gd")
const FcSpectate := preload("fc_spectate.gd")
const FcScopeBody := preload("fc_scope_body.gd")
const FcNetLink := preload("fc_net_link.gd")
const FcTickBudget := preload("fc_tick_budget.gd")
const TagRules := preload("fc_name_tag_rules.gd")
## gs-player-char API level with GSHumanoidFigure.skeleton_self_process.
const SKELETON_QUIET_LEVEL := 51
## gs-player-char API level with GSHumanoidFigure.air_legs_free.
const AIR_LEGS_LEVEL := 89

## The client's own console: its local commands and every `cl_*` var it registers ([method _local_commands]), once at setup.
## Each var's getter and setter run on a console command, never per frame. The layer under
## [code]fc_presentation_vars_and_frame.gd[/code], which draws the frame.

func _local_commands() -> GSConsoleLocal:
	var local := GSConsoleLocal.new()

	local.add_command(&"quit", "Leave the match", func(_a: PackedStringArray) -> Variant:
		get_tree().quit()
		return null
	)
	local.add_command(&"audio", "Show the audio system", func(_a: PackedStringArray) -> Variant:
		return audio.describe_lines()
	)
	local.add_command(&"fx", "Show the effects system", func(_a: PackedStringArray) -> Variant:
		return fx.describe_lines()
	)
	local.add_var(&"cl_penetration_decals", "1 marks both faces of a wall a shot passed through and each ricochet, 0 draws none.",
		func() -> Variant: return 1 if fx.config.penetration_decals else 0,
		func(v: Variant) -> Variant:
			var _set := settings.set_value(&"penetration_decals", str(v).strip_edges() != "0")
			fx.config.penetration_decals = settings.get_bool(&"penetration_decals", true)
			return GSResult.success(1 if fx.config.penetration_decals else 0)
	)
	local.add_var(&"cl_respawn_jump_gate", "1 swallows Space after a death until it is released, so the key that skips the kill view does not jump on the respawn; 0 lets it through.",
		func() -> Variant: return 1 if settings.get_bool(&"respawn_jump_gate", true) else 0,
		func(v: Variant) -> Variant:
			var _set := settings.set_value(&"respawn_jump_gate", str(v).strip_edges() != "0")
			return GSResult.success(1 if settings.get_bool(&"respawn_jump_gate", true) else 0)
	)
	_add_hitmarker_vars(local)
	_add_perf_vars(local)
	local.add_var(&"cl_def_cache", "1 keeps one weapon catalogue for watched hands' lookups; 0 builds it again on each (a reload start, a fitted code).",
		func() -> Variant: return 1 if _addon_static(AwWeaponCatalogue, &"def_cache", false) else 0,
		func(v: Variant) -> Variant:
			return GSResult.success(1 if _addon_static(AwWeaponCatalogue, &"def_cache", false, str(v).strip_edges() != "0") else 0))
	local.add_var(&"cl_glove_cache", "1 remembers each gun texture's colour for the first-person glove contrast; 0 reads it back on every equip.",
		func() -> Variant: return 1 if _addon_static(AwViewArms, &"albedo_cache", false) else 0,
		func(v: Variant) -> Variant:
			return GSResult.success(1 if _addon_static(AwViewArms, &"albedo_cache", false, str(v).strip_edges() != "0") else 0)
	)
	local.add_var(&"cl_native_world_hold", "1 hands held guns' pose arithmetic to GameSpice Sim when its library is loaded (the script's answer to the bit); 0 runs the script. Without the library or an fc-weapons that has it, this stays 0.",
		func() -> Variant: return 1 if _addon_static(AwWorldModel, &"native_hold", false) else 0,
		func(v: Variant) -> Variant:
			return GSResult.success(1 if _addon_static(AwWorldModel, &"native_hold", false, str(v).strip_edges() != "0") else 0)
	)
	_add_remote_vars(local)
	_add_remote_pose_vars(local)
	_add_remote_render_vars(local)
	_add_slow_frame_vars(local)
	_add_killcam_vars(local)
	local.add_var(&"cl_pose_debug", "1 draws the held weapon's grip sockets, the hand targets and the arm bones over the view.",
		func() -> Variant: return 1 if FcViewArms.debug_pose else 0,
		func(v: Variant) -> Variant:
			FcViewArms.debug_pose = str(v).strip_edges() == "1"
			return GSResult.success(1 if FcViewArms.debug_pose else 0)
	)
	_add_arm_vars(local)
	FcFlagCarry.bind_console(local, settings)
	var _icons_bound := FcWeaponIcons.shared.bind_console(local)
	_add_view_vars(local)
	local.add_command(&"where", "Where this client thinks it is", func(_a: PackedStringArray) -> Variant:
		# The one thing no assertion and no screenshot can give you, and the reason FcClient
		# already logs a position once a second: when a browser client draws sky in every direction.
		if client == null or not client.has_method("describe_position"):
			return "no client"
		return client.call("describe_position")
	)

	local.add_command(&"solo_map", "Change the map of this offline match, as the M menu does: solo_map <id>", func(a: PackedStringArray) -> Variant:
		# The in-process web match has no server console, so gs-server-deploy's rotation check (a page
		# changing maps back to back, the wasm heap's real test) types this instead of paging the M menu.
		if client == null or not client.has_method("change_from_menu"):
			return "no client"
		if a.size() < 1 or a[0].is_empty():
			return "usage: solo_map <map id>"
		client.call("change_from_menu", StringName("map:" + a[0]))
		return "changing to %s" % a[0]
	)

	return local


## cl_hitmarker and cl_hitmarker_hp: the hit marker on, its HP counter off, by default.
func _add_hitmarker_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"cl_hitmarker", "1 flashes the hit marker round the crosshair when your hit is confirmed (the default), 0 hides it.",
		func() -> Variant: return 1 if settings.get_bool(&"hitmarker", true) else 0,
		func(v: Variant) -> Variant:
			var _set := settings.set_value(&"hitmarker", str(v).strip_edges() != "0")
			return GSResult.success(1 if settings.get_bool(&"hitmarker", true) else 0)
	)
	local.add_var(&"cl_hitmarker_hp", "1 also raises the damage number (HP counter) off what you hit, 0 shows none (the default).",
		func() -> Variant: return 1 if settings.get_bool(&"hitmarker_hp", false) else 0,
		func(v: Variant) -> Variant:
			var _set := settings.set_value(&"hitmarker_hp", str(v).strip_edges() == "1")
			return GSResult.success(1 if settings.get_bool(&"hitmarker_hp", false) else 0)
	)


## The figure's skeleton switch (gs-player-char 51), read through the script so an older addon still parses: true there.
func _skeleton_self_process() -> bool:
	if GSAddonApi.build_level("gs_player_char") < SKELETON_QUIET_LEVEL:
		return true
	return bool(_skeleton_script().get(&"skeleton_self_process"))  # perf-lint: allow dynamic_call console read only; an older gs-player-char has no such static


## The figure's air-legs switch (gs-player-char 89), read through the script so an older addon still parses: false there.
func _air_legs_free() -> bool:
	if GSAddonApi.build_level("gs_player_char") < AIR_LEGS_LEVEL:
		return false
	return _skeleton_script().get(&"air_legs_free") == true  # perf-lint: allow dynamic_call console read only; an older gs-player-char has no such static


## The script in GSHumanoidFigure's chain that declares the static (gs_humanoid_figure_tuning.gd today): [method Object.get]
## and [method Object.set] on a script see only its own statics, so asking GSHumanoidFigure itself returns null.
func _skeleton_script() -> Script:
	var script: Script = GSHumanoidFigure
	while script != null:
		if script.get(&"skeleton_self_process") != null:  # perf-lint: allow dynamic_call console read only, a short walk up the figure's chain
			return script
		script = script.get_base_script()
	return GSHumanoidFigure


## Kill-cam recording rate and pose LOD.
func _add_killcam_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"cl_killview_delay", "Seconds you watch your own body fall after dying before the kill view / final killcam starts (2 is the default; 0 starts at once; Space respawns meanwhile where the kill view may be skipped).",
		func() -> Variant: return FcSpectate.killview_delay,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() < 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_killview_delay takes seconds, 0 or more")
			FcSpectate.killview_delay = text.to_float()
			return GSResult.success(FcSpectate.killview_delay)
	)
	local.add_var(&"cl_finalkill_delay", "Seconds between a match's last kill and the final killcam (4 is the default; 0 starts at once).",
		func() -> Variant: return FcSpectate.finalkill_delay,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() < 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_finalkill_delay takes seconds, 0 or more")
			FcSpectate.finalkill_delay = text.to_float()
			return GSResult.success(FcSpectate.finalkill_delay)
	)
	local.add_var(&"cl_killcam_crowd", "Above this many players the kill-cam records at cl_killcam_crowd_hz instead of cl_killcam_hz (0: never; 24 is the default).",
		func() -> Variant: return FcKillcamBodies.crowd_players,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int() or text.to_int() < 0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_killcam_crowd takes a whole number of players, 0 or more")
			FcKillcamBodies.crowd_players = text.to_int()
			return GSResult.success(FcKillcamBodies.crowd_players)
	)
	local.add_var(&"cl_killcam_crowd_hz", "Most times a second the kill-cam records every body above cl_killcam_crowd players (0: every frame; 15 is the default).",
		func() -> Variant: return FcKillcamBodies.crowd_hz,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() < 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_killcam_crowd_hz takes a number, 0 or more")
			FcKillcamBodies.crowd_hz = text.to_float()
			return GSResult.success(FcKillcamBodies.crowd_hz)
	)
	local.add_var(&"cl_killcam_hz", "Most times a second the kill-cam records every body while no replay plays (0: every frame; 30 is the default).",
		func() -> Variant: return FcKillcamBodies.record_hz,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float():
				return GSResult.fail(GSError.CODE_INVALID, "cl_killcam_hz takes a number")
			FcKillcamBodies.record_hz = maxf(text.to_float(), 0.0)
			return GSResult.success(FcKillcamBodies.record_hz)
	)
	local.add_var(&"cl_killcam_native", "1 records every body for the kill-cam in one gs-sim call; 0 reads them in script (1 is the default).",
		func() -> Variant: return 1 if FcKillcamBodies.FcKillcamNative.enabled else 0,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if text != "0" and text != "1":
				return GSResult.fail(GSError.CODE_INVALID, "cl_killcam_native takes 0 or 1")
			FcKillcamBodies.FcKillcamNative.enabled = text == "1"
			return GSResult.success(1 if FcKillcamBodies.FcKillcamNative.enabled else 0)
	)
	local.add_var(&"cl_killcam_pose_lod", "1 keeps a far or unseen body's last kill-cam pose while its animation LOD has not moved it, instead of reading every bone again; 0 reads every body each pose (1 is the default).",
		func() -> Variant: return 1 if FcKillcamBodies.pose_lod else 0,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if text != "0" and text != "1":
				return GSResult.fail(GSError.CODE_INVALID, "cl_killcam_pose_lod takes 0 or 1")
			FcKillcamBodies.pose_lod = text == "1"
			return GSResult.success(1 if FcKillcamBodies.pose_lod else 0)
	)


## Frame-report and per-frame build limits.
func _add_perf_vars(local: GSConsoleLocal) -> void:
	preload("fc_render_cvars.gd").add_vars(local)
	preload("fc_render_cuts.gd").add_vars(local)
	preload("fc_hitch_cvars.gd").add_vars(local)
	preload("fc_view_cvars.gd").add_vars(local)
	local.add_var(&"cl_perf", "Seconds between frame reports in the log (arena.perf); 0 is off.",
		func() -> Variant: return FcFrameProbe.interval,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float():
				return GSResult.fail(GSError.CODE_INVALID, "cl_perf takes a number of seconds")
			FcFrameProbe.set_interval(text.to_float())
			return GSResult.success(FcFrameProbe.interval)
	)
	local.add_var(&"cl_perf_split", "1 splits p_controller in the cl_perf report into the controller's phases (ctl_*) and the native motor's engine queries (mt_*); 0 is off.",
		func() -> Variant: return 1 if FcFrameProbe.split else 0,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int():
				return GSResult.fail(GSError.CODE_INVALID, "cl_perf_split takes 0 or 1")
			FcFrameProbe.set_split(text.to_int() != 0)
			return GSResult.success(1 if FcFrameProbe.split else 0)
	)
	local.add_var(&"cl_held_equips", "Most remote bodies that build a newly held gun in one frame; the rest wait a frame (0: no limit; 2 is the default).",
		func() -> Variant: return FcPlayer.held_equips_per_frame,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int():
				return GSResult.fail(GSError.CODE_INVALID, "cl_held_equips takes a whole number")
			FcPlayer.held_equips_per_frame = clampi(text.to_int(), 0, 64)
			return GSResult.success(FcPlayer.held_equips_per_frame)
	)
	local.add_var(&"cl_portrait_builds", "Most scoreboard portraits rendered in one frame (0: no limit; 1 is the default).",
		func() -> Variant: return FcHud.FcHudGlance.PortraitCache.builds_per_frame,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int():
				return GSResult.fail(GSError.CODE_INVALID, "cl_portrait_builds takes a whole number")
			FcHud.FcHudGlance.PortraitCache.builds_per_frame = clampi(text.to_int(), 0, 64)
			return GSResult.success(FcHud.FcHudGlance.PortraitCache.builds_per_frame)
	)
	local.add_var(&"cl_portrait_keep", "Portraits kept for players who drop out of the ranked row, so rank changes do not re-render them (24 is the default).",
		func() -> Variant: return FcHud.FcHudGlance.PortraitCache.keep_extra,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int():
				return GSResult.fail(GSError.CODE_INVALID, "cl_portrait_keep takes a whole number")
			FcHud.FcHudGlance.PortraitCache.keep_extra = clampi(text.to_int(), 0, 128)
			return GSResult.success(FcHud.FcHudGlance.PortraitCache.keep_extra)
	)
	local.add_var(&"cl_fx_pool_idle", "Most idle meshes each player's shot effects keep for reuse; a release past it frees the mesh (-1: keep all; 8 is the default).",
		func() -> Variant: return _addon_static(GSFxMeshPool, &"max_idle", -1),
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int():
				return GSResult.fail(GSError.CODE_INVALID, "cl_fx_pool_idle takes a whole number")
			fx_pool_idle = clampi(text.to_int(), -1, 256)
			return GSResult.success(_addon_static(GSFxMeshPool, &"max_idle", -1, fx_pool_idle))
	)
	local.add_var(&"cl_fx_pool", "1 reuses grenade smoke and fire clouds through the effects pool (the default); 0 builds and frees each cloud and drops the pooled ones.",
		func() -> Variant: return 1 if AwGrenadeFx.pool_clouds else 0,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if text != "0" and text != "1":
				return GSResult.fail(GSError.CODE_INVALID, "cl_fx_pool takes 0 or 1")
			AwGrenadeFx.configure_pool(fx, text == "1")
			return GSResult.success(1 if AwGrenadeFx.pool_clouds else 0)
	)


## How far recoil turns the views, and the weapon sprite switch.
func _add_view_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"cl_recoil_view", "How far each shot's recoil turns your view: 0 keeps the crosshair still (bullets still climb), 1 as tuned, up to 5.",
		func() -> Variant: return FcRecoilView.scale,
		func(v: Variant) -> Variant:
			FcRecoilView.scale = clampf(float(str(v).strip_edges()), 0.0, 5.0)
			return GSResult.success(FcRecoilView.scale)
	)
	local.add_var(&"cl_killcam_recoil", "How far the killer's recoil turns the killcam view: 0 holds it still, 1 as they saw it (default), up to 5.",
		func() -> Variant: return FcKillPovRecoil.scale,
		func(v: Variant) -> Variant:
			FcKillPovRecoil.scale = clampf(float(str(v).strip_edges()), 0.0, 5.0)
			return GSResult.success(FcKillPovRecoil.scale)
	)
	local.add_var(&"cl_weapon_sprites", "1 draws the held weapon as a flat sprite (view model and held), 0 the 3D models.",
		func() -> Variant: return 1 if FcWeaponIcons.shared.sprites else 0,
		func(v: Variant) -> Variant:
			FcWeaponIcons.shared.sprites = str(v).strip_edges() == "1"
			return GSResult.success(1 if FcWeaponIcons.shared.sprites else 0)
	)


## The remote-body thinning variables (FcPlayer.present_lod).
func _add_remote_lod_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"cl_remote_occlusion", "1 treats a remote player behind the level's walls (nothing of it in line of sight) as out of sight, 0 only by the view frustum.",
		func() -> Variant: return 1 if FcPlayer.occlusion_enabled else 0,
		func(v: Variant) -> Variant:
			FcPlayer.occlusion_enabled = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.occlusion_enabled else 0)
	)
	local.add_var(&"cl_remote_lod_every", "Frames between updates of a remote player out of sight (1 or more; 1 turns it off; 4 is the default, 8 in a browser).",
		func() -> Variant: return FcPlayer.lod_off_every,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int() or text.to_int() < 1:
				return GSResult.fail(GSError.CODE_INVALID, "cl_remote_lod_every takes a whole number of frames, 1 or more")
			FcPlayer.lod_off_every = text.to_int()
			return GSResult.success(FcPlayer.lod_off_every)
	)
	local.add_var(&"cl_remote_lod_scale", "Factor on the remote-body LOD distances (anim gate 8/20 m, every 2nd/4th frame 45/90 m); under 1 thins nearer bodies (1 is the default).",
		func() -> Variant: return FcPlayer.lod_scale,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() <= 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_remote_lod_scale takes a number above 0")
			FcPlayer.lod_scale = text.to_float()
			return GSResult.success(FcPlayer.lod_scale)
	)
	local.add_var(&"cl_remote_lod_crowd", "Above this many players the remote-body LOD distances are also times cl_remote_lod_crowd_scale (0: never; 24 is the default).",
		func() -> Variant: return FcPlayer.lod_crowd_players,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int() or text.to_int() < 0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_remote_lod_crowd takes a whole number of players, 0 or more")
			FcPlayer.lod_crowd_players = text.to_int()
			return GSResult.success(FcPlayer.lod_crowd_players)
	)
	local.add_var(&"cl_remote_lod_crowd_scale", "Factor on the remote-body LOD distances above cl_remote_lod_crowd players (1: as in a small game; 0.67 is the default).",
		func() -> Variant: return FcPlayer.lod_crowd_scale,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() <= 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_remote_lod_crowd_scale takes a number above 0")
			FcPlayer.lod_crowd_scale = text.to_float()
			return GSResult.success(FcPlayer.lod_crowd_scale)
	)


## Which remote-body passes run in gs-sim rather than script.
func _add_remote_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"cl_remote_lod", "1 draws remote players nobody can see (off screen, far away) less often; 0 presents every remote player every frame.",
		func() -> Variant: return 1 if FcPlayer.present_lod_enabled else 0,
		func(v: Variant) -> Variant:
			FcPlayer.present_lod_enabled = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.present_lod_enabled else 0)
	)
	local.add_var(&"cl_remote_lod_native", "1 judges every remote player's present tier in one native call per frame (when the gs-sim library has it); 0 judges each in script. Same answers either way.",
		func() -> Variant: return 1 if FcPlayer.present_native else 0,
		func(v: Variant) -> Variant:
			FcPlayer.present_native = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.present_native else 0)
	)
	local.add_var(&"cl_remote_present_native", "1 thins every remote player's presents in the same native object and calls script only for the players drawn this frame (with cl_remote_lod_native and a gs-sim library that has it); 0 thins each in script. Same presents either way.",
		func() -> Variant: return 1 if FcPlayer.present_schedule_native else 0,
		func(v: Variant) -> Variant:
			FcPlayer.present_schedule_native = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.present_schedule_native else 0)
	)
	local.add_var(&"cl_remote_follow_events", "1 looks for remote players whose side's body changed only after a side, a body or the team bodies changed; 0 asks every player every frame. Same bodies either way.",
		func() -> Variant: return 1 if FcPlayer.follow_events else 0,
		func(v: Variant) -> Variant:
			FcPlayer.follow_events = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.follow_events else 0)
	)
	local.add_var(&"cl_remote_follow_native", "Off by default (slower in a measure of 32 bodies). 1 has gs-sim pick the remote players whose side's body changed, so script checks only those (with cl_remote_lod_native and a gs-sim library that has follow_changes); 0 asks every player in script. Same bodies either way.",
		func() -> Variant: return 1 if FcPlayer.follow_native else 0,
		func(v: Variant) -> Variant:
			FcPlayer.follow_native = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.follow_native else 0)
	)
	local.add_var(&"cl_drawn_feet_native", "Off by default (slower in a measure of 32 bodies). 1 has gs-sim write every remote player's drawn feet for the lag pass in one call (with a gs-sim library that has write_feet); 0 loops in script. Same feet either way.",
		func() -> Variant: return 1 if FcPlayer.feet_native else 0,
		func(v: Variant) -> Variant:
			FcPlayer.feet_native = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.feet_native else 0)
	)
	local.add_var(&"cl_remote_occlusion_native", "1 casts the rays of cl_remote_occlusion in gs-sim (with cl_remote_gather_native and a gs-sim library that has hidden_behind); 0 casts them in script. Same answers either way.",
		func() -> Variant: return 1 if FcPlayer.occlusion_native else 0,
		func(v: Variant) -> Variant:
			FcPlayer.occlusion_native = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.occlusion_native else 0)
	)
	local.add_var(&"cl_remote_tag_quiet_native", "1 leaves an enemy's hidden name tag alone until the crosshair nears the body, watched in gs-sim (with cl_remote_gather_native and a gs-sim library that has wake_tags); 0 works out every tag. Same tags either way.",
		func() -> Variant: return 1 if FcPlayer.native_tag_quiet else 0,
		func(v: Variant) -> Variant:
			FcPlayer.native_tag_quiet = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.native_tag_quiet else 0)
	)
	local.add_var(&"cl_remote_gather_native", "1 reads every remote player's position for the crowd judgement in gs-sim (with cl_remote_lod_native and a gs-sim library that has classify_nodes); 0 gathers in script. Same judgement either way.",
		func() -> Variant: return 1 if FcPlayer.gather_native else 0,
		func(v: Variant) -> Variant:
			FcPlayer.gather_native = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.gather_native else 0)
	)


## How remote bodies are judged out of sight, how often their clips step, and how their figures are posed.
func _add_remote_pose_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"cl_remote_lod_frustum", "1 judges a remote player out of sight by the camera's real view frustum, 0 by a wide cone round the view axis.",
		func() -> Variant: return 1 if FcPlayer.lod_frustum else 0,
		func(v: Variant) -> Variant:
			FcPlayer.lod_frustum = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.lod_frustum else 0)
	)
	local.add_var(&"cl_remote_anim_gate", "1 also thins remote bodies by game time (clip at most 60 Hz past 8 m, 30 Hz past 20 m, off-sight at most 10 Hz); matters above ~100 fps.",
		func() -> Variant: return 1 if FcPlayer.anim_gate_enabled else 0,
		func(v: Variant) -> Variant:
			FcPlayer.anim_gate_enabled = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.anim_gate_enabled else 0)
	)
	local.add_var(&"cl_remote_still_anim_hz", "Most clip steps a second for a remote body standing still past 8 m (its idle; 0: off, 10 is the default). Any move, turn or shot wakes it at once.",
		func() -> Variant: return FcPlayer.still_anim_hz,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() < 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_remote_still_anim_hz takes a number of steps a second, 0 (off) or more")
			FcPlayer.still_anim_hz = text.to_float()
			return GSResult.success(FcPlayer.still_anim_hz)
	)
	local.add_var(&"cl_fire_budget_us", "Microseconds a frame spends drawing other bodies' shots (flash, tracer, impact, report); the rest wait for the next frames. 0 draws every shot the frame it arrives.",
		func() -> Variant: return FcPlayer.fire_budget_usec,
		func(v: Variant) -> Variant:
			FcPlayer.fire_budget_usec = maxi(0, int(str(v).to_float()))
			return GSResult.success(FcPlayer.fire_budget_usec)
	)
	local.add_var(&"cl_fire_max_wait", "Frames another body's shot may wait for the cl_fire_budget_us budget before it is drawn anyway; 0 = no limit.",
		func() -> Variant: return FcPlayer.fire_max_wait,
		func(v: Variant) -> Variant:
			FcPlayer.fire_max_wait = maxi(0, int(str(v).to_float()))
			return GSResult.success(FcPlayer.fire_max_wait)
	)
	local.add_var(&"cl_figure_budget_us", "Microseconds a frame spends stepping body figures; the rest carry to the next frames (each steps with its own delta). 0 steps them all the frame they are queued.",
		func() -> Variant: return FcPlayer.figure_budget_usec,
		func(v: Variant) -> Variant:
			FcPlayer.figure_budget_usec = maxi(0, int(str(v).to_float()))
			return GSResult.success(FcPlayer.figure_budget_usec)
	)
	local.add_var(&"cl_figure_max_wait", "Frames a carry of figures may last before they are all stepped anyway; 0 = no limit.",
		func() -> Variant: return FcPlayer.figure_max_wait,
		func(v: Variant) -> Variant:
			FcPlayer.figure_max_wait = maxi(0, int(str(v).to_float()))
			return GSResult.success(FcPlayer.figure_max_wait)
	)
	local.add_var(&"cl_figure_batch", "1 steps every body's figure in one batch a frame (one native call a stage for them all, with gs-player-char 50 and a gs-sim library that has it); 0 steps each figure on its own. Same poses either way.",
		func() -> Variant: return 1 if FcPlayer.figure_batch else 0,
		func(v: Variant) -> Variant:
			FcPlayer.figure_batch = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.figure_batch else 0)
	)
	local.add_var(&"cl_figure_air_legs", "1 (default) draws a body's legs as posed while it is off the floor, so a take-off's held knee never leaves the shoe off the leg; 0 holds them to the limb turn rate.",
		func() -> Variant: return 1 if _air_legs_free() else 0,
		func(v: Variant) -> Variant:
			if GSAddonApi.build_level("gs_player_char") < AIR_LEGS_LEVEL:
				return GSResult.fail(GSError.CODE_STATE, "gs_player_char %d has no air_legs_free (needs %d)" % [GSAddonApi.build_level("gs_player_char"), AIR_LEGS_LEVEL])
			_skeleton_script().set(&"air_legs_free", str(v).strip_edges() != "0")  # perf-lint: allow dynamic_call console write only; an older gs-player-char has no such static
			return GSResult.success(1 if _air_legs_free() else 0)
	)
	local.add_var(&"cl_remote_pose_skip", "1 leaves a remote body's placement alone while its drawn turn and lean are unchanged, 0 writes it every frame.",
		func() -> Variant: return 1 if FcPlayer.pose_skip_enabled else 0,
		func(v: Variant) -> Variant:
			FcPlayer.pose_skip_enabled = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.pose_skip_enabled else 0)
	)
	local.add_var(&"cl_skeleton_self_process", "1 keeps the engine's per-frame modifier scan on every body's skeleton, 0 (default) sets a skeleton with no modifier to manual. Read when a body is built.",
		func() -> Variant: return 1 if _skeleton_self_process() else 0,
		func(v: Variant) -> Variant:
			var on := str(v).strip_edges() != "0"
			if GSAddonApi.build_level("gs_player_char") < SKELETON_QUIET_LEVEL:
				return GSResult.fail(GSError.CODE_STATE, "gs_player_char %d has no skeleton_self_process (needs %d)" % [GSAddonApi.build_level("gs_player_char"), SKELETON_QUIET_LEVEL])
			_skeleton_script().set(&"skeleton_self_process", on)
			return GSResult.success(1 if _skeleton_self_process() else 0)
	)


## The native remote render stages (gs-sim remote_render) and their parity check.
func _add_remote_render_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"cl_remote_pipeline_native", "1 (default) lets each native remote render stage (cl_native_r_held/tag/anim/gate/pose) run in gs-sim as its own cvar says; 0 runs every one in script. Same bodies, guns and tags either way.",
		func() -> Variant: return 1 if FcPlayer.remote_pipeline_native else 0,
		func(v: Variant) -> Variant:
			FcPlayer.remote_pipeline_native = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.remote_pipeline_native else 0)
	)
	local.add_var(&"cl_native_r_held", "1 runs every remote player's held-gun retell gate and shot count in one gs-sim call per frame (when the library has remote_render); 0 runs each in script. Same guns either way.",
		func() -> Variant: return 1 if FcPlayer.native_r_held else 0,
		func(v: Variant) -> Variant:
			FcPlayer.native_r_held = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.native_r_held else 0)
	)
	local.add_var(&"cl_native_r_tag", "1 places every remote player's name tag in one gs-sim call per frame (when the library has remote_render); 0 places each in script. Same tags either way.",
		func() -> Variant: return 1 if FcPlayer.native_r_tag else 0,
		func(v: Variant) -> Variant:
			FcPlayer.native_r_tag = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.native_r_tag else 0)
	)
	local.add_var(&"cl_native_r_tag_steady", "1 leaves a settled name tag to gs-sim, which sizes, fades and places it every frame (with cl_native_r_tag and a gs-sim library that has step_tags); 0 works out every tag in script. Same tags either way.",
		func() -> Variant: return 1 if FcPlayer.native_tag_steady else 0,
		func(v: Variant) -> Variant:
			FcPlayer.native_tag_steady = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.native_tag_steady else 0)
	)
	local.add_var(&"cl_native_r_anim", "1 computes every remote player's figure motion numbers in one gs-sim call per frame (when the library has remote_render); 0 computes each in script. Same figures either way.",
		func() -> Variant: return 1 if FcPlayer.native_r_anim else 0,
		func(v: Variant) -> Variant:
			FcPlayer.native_r_anim = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.native_r_anim else 0)
	)
	local.add_var(&"cl_native_r_gate", "1 runs every remote player's anim gate (whose clip steps this frame, and the still test) in one gs-sim call per frame (when the library has remote_render); 0 runs each in script. Same steps either way.",
		func() -> Variant: return 1 if FcPlayer.native_r_gate else 0,
		func(v: Variant) -> Variant:
			FcPlayer.native_r_gate = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.native_r_gate else 0)
	)
	local.add_var(&"cl_native_r_due", "1 lets the held-gun and anim gates answer only the remote players with something to do this frame (when the library has remote_render rest); 0 visits every presented player. Same frames either way.",
		func() -> Variant: return 1 if FcPlayer.native_r_due else 0,
		func(v: Variant) -> Variant:
			FcPlayer.native_r_due = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.native_r_due else 0)
	)
	local.add_var(&"cl_native_r_rows", "1 (default) presents a remote player with nothing changed since the last frame wholly in gs-sim (when the library has remote_render crowd_step); 0 presents each in script. Same frames either way.",
		func() -> Variant: return 1 if FcPlayer.native_r_rows else 0,
		func(v: Variant) -> Variant:
			FcPlayer.native_r_rows = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.native_r_rows else 0)
	)
	local.add_var(&"cl_native_r_pose", "1 (default) turns every remote player's body (its yaw and wall-run roll, skipping one already turned) in one gs-sim call per frame (when the library has remote_render pose); 0 turns each in script. Same turns either way.",
		func() -> Variant: return 1 if FcPlayer.native_r_pose else 0,
		func(v: Variant) -> Variant:
			FcPlayer.native_r_pose = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.native_r_pose else 0)
	)
	local.add_var(&"cl_nametag_declutter", "1 (default) draws only the first of the name tags that overlap on screen: an enemy's before a team-mate's, then the nearest. 0 draws them all. Needs a gs-ui with the sweep (API 44).",
		func() -> Variant: return 1 if TagRules.declutter else 0,
		func(v: Variant) -> Variant:
			TagRules.declutter = str(v).strip_edges() != "0"
			return GSResult.success(1 if TagRules.declutter else 0)
	)
	local.add_var(&"cl_native_r_parity", "1 also works out the script's answer for each native render stage (cl_native_r_held/tag/anim/gate/pose) and counts mismatches; test only, costs both paths.",
		func() -> Variant: return 1 if FcPlayer.render_parity else 0,
		func(v: Variant) -> Variant:
			FcPlayer.render_parity = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcPlayer.render_parity else 0)
	)


## What a client sheds while its network or its frames fall behind.
func _add_slow_frame_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"cl_snapshot_coalesce", "1 decodes only the newest snapshot a network poll brings and drops older ones as lost (on in a browser), 0 decodes every one.",
		func() -> Variant: return 1 if FcNetLink.coalesce else 0,
		func(v: Variant) -> Variant:
			FcNetLink.coalesce = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcNetLink.coalesce else 0)
	)
	local.add_var(&"cl_shed_slow_frames", "1 drops distant one-shot sounds (past 12 m, beyond 2 a frame) while a client's frames run longer than 4 ticks (on in a browser), 0 plays them all.",
		func() -> Variant: return 1 if FcTickBudget.shed_slow_frames else 0,
		func(v: Variant) -> Variant:
			FcTickBudget.shed_slow_frames = str(v).strip_edges() != "0"
			return GSResult.success(1 if FcTickBudget.shed_slow_frames else 0)
	)
	_add_remote_lod_vars(local)
	_add_figure_vars(local)


## The remote figures' own ranges (gs-player-char 27 reads them live; an older addon keeps its constants and refuses).
func _add_figure_vars(local: GSConsoleLocal) -> void:
	var _lift: Variant = _addon_static(GSHumanoidFigure, &"lift_range", 0.0, FcPlayer.figure_lift_range)
	for row: Array in [
		[&"cl_figure_shadow_range", &"shadow_range", GSHumanoidFigure.SHADOW_RANGE, "Metres past which a remote body casts no shadow (0: at every distance; 28 is the default)."],
		[&"cl_figure_draw_range", &"draw_range", GSHumanoidFigure.DRAW_RANGE, "Metres past which a remote body and its gun are not drawn (0: at every distance; 140 is the default)."],
		[&"cl_figure_lift_range", &"lift_range", 0.0, "Metres past which (or out of view) a remote body stands on the floor only on the frames its clip steps (0: every frame; 22 is the default)."],
		[&"cl_figure_lod_bias", &"lod_bias", GSHumanoidFigure.LOD_BIAS, "The body mesh's LOD bias: under 1 its simpler levels come nearer (above 0; 0.4 is the default)."],
	]:
		var cvar: StringName = row[0]
		var field: StringName = row[1]
		var fallback: float = row[2]
		local.add_var(cvar, row[3],
			func() -> Variant: return _addon_static(GSHumanoidFigure, field, fallback),
			func(v: Variant) -> Variant:
				var text := str(v).strip_edges()
				var least := 0.0 if field != &"lod_bias" else 1e-6
				if not text.is_valid_float() or not is_finite(text.to_float()) or text.to_float() < least:
					return GSResult.fail(GSError.CODE_INVALID, "%s takes a number, %s" % [cvar, "above 0" if least > 0.0 else "0 or more"])
				var have: Variant = _addon_static(GSHumanoidFigure, field, null, text.to_float())
				if have == null:
					return GSResult.fail(GSError.CODE_UNSUPPORTED, "%s needs gs-player-char 27" % cvar)
				if field == &"draw_range":
					FcPlayer.figure_draw_range = have
				elif field == &"lift_range":
					FcPlayer.figure_lift_range = have
				return GSResult.success(have)
		)


## The first-person arm tuning variables.
func _add_arm_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"cl_fp_hand_scale", "Multiplier on the first-person hand size of every weapon (1: as the weapon's profile says).",
		func() -> Variant: return FcViewArms.hand_scale_mult,
		func(v: Variant) -> Variant:
			FcViewArms.hand_scale_mult = clampf(str(v).to_float(), 0.1, 3.0)
			return GSResult.success(FcViewArms.hand_scale_mult)
	)
	local.add_var(&"cl_fp_forearm_scale", "Multiplier on the first-person forearm size of every weapon (1: as the weapon's profile says).",
		func() -> Variant: return FcViewArms.forearm_scale_mult,
		func(v: Variant) -> Variant:
			FcViewArms.forearm_scale_mult = clampf(str(v).to_float(), 0.2, 3.0)
			return GSResult.success(FcViewArms.forearm_scale_mult)
	)
	local.add_var(&"cl_fp_scope_arms_hide", "Aim fraction (0 to 1) at which a scoped weapon's first-person arms hide (-1: each weapon's own, 1.0 by default).",
		func() -> Variant: return FcViewArms.scope_arms_hide_override,
		func(v: Variant) -> Variant:
			FcViewArms.scope_arms_hide_override = clampf(str(v).to_float(), -1.0, 1.0)
			return GSResult.success(FcViewArms.scope_arms_hide_override)
	)
	FcScopePrefs.bind_cvars(local)
	FcScopeBody.bind_cvars(local)
	if ResourceLoader.exists("res://addons/gs_weather/runtime/gs_snow_cover.gd"):
		(load(preload("fc_paths.gd").rebase("res://game/fc_weather_view.gd")) as GDScript).call(&"bind_cvars", local)
	local.add_var(&"cl_fp_hold_depth", "Share of the viewmodel_fov size the first-person gun gives back by sitting farther out (0 to 1; 0 by default, 1 is the old far, small gun).",
		func() -> Variant: return FcViewArms.hold_depth_comp,
		func(v: Variant) -> Variant:
			var depth := str(v).to_float()
			if not str(v).is_valid_float() or depth < 0.0 or depth > 1.0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_fp_hold_depth takes 0 to 1, not %s." % str(v))
			FcViewArms.hold_depth_comp = depth
			return GSResult.success(depth)
	)
	local.add_var(&"cl_fp_max_lean", "Most the first-person arms lean toward a hand out of reach (-1: each weapon's own, 0.4 by default; 0 is no lean).",
		func() -> Variant: return FcViewArms.max_lean_override,
		func(v: Variant) -> Variant:
			FcViewArms.max_lean_override = clampf(str(v).to_float(), -1.0, 3.0)
			return GSResult.success(FcViewArms.max_lean_override)
	)
	local.add_var(&"cl_fp_look_down_back", "Metres your own body trails back as the view tips fully down (-1: the player's own setting, 0.65 by default).",
		func() -> Variant: return FcPlayer.look_down_back_override,
		func(v: Variant) -> Variant:
			FcPlayer.look_down_back_override = clampf(str(v).to_float(), -1.0, 2.0)
			return GSResult.success(FcPlayer.look_down_back_override)
	)

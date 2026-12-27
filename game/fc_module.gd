extends "fc_module_build.gd"


const FcTeamMenu := preload("fc_team_menu.gd")
const _Content := preload("fc_content.gd")
const FcRenamedNames := preload("fc_renamed_names.gd")
const FcProfilerContext := preload("fc_profiler_context.gd")
const _Profiler := preload("res://addons/gs_game/runtime/gs_game_profiler.gd")
const FcRespawnCvars := preload("fc_respawn_cvars.gd")
const FcCollisionMode := preload("fc_collision_mode.gd")
## fc-weapons' `AwWeaponGroups` (API 14), loaded by path: a build on an older fc-weapons has no such class, and naming it would not parse.
const WEAPON_GROUPS_SCRIPT := "res://addons/fc_weapons/aw_weapon_groups.gd"


func _module_name() -> String:
	return "arena"


func _map_config_game() -> String:
	return "game-fatal-contact"


## FFA stays solid; see [method FcGame.block_side].
func _noblock_side(id: Variant) -> Variant:
	return game.block_side(id)


## The download groups a joining web client needs, per addon dir: gs-server-deploy's host announces them, and the shell fetches
## only those of the fc-weapons pack. Every weapon this server can hand out (loadouts, pickups, drops, admin gives all come from
## the catalogue), because a group the client did not fetch cannot be added while it plays.
func addon_groups() -> Dictionary:
	var ids: Array = []

	for def: GSWeaponDef in _Content.weapons():
		ids.append(def.id)

	return {"fc_weapons": weapon_groups(ids)}


## The fc-weapons groups that hold [param ids]' art, or `["*"]` (everything) when that cannot be known for sure:
## an fc-weapons older than API 14, or a weapon that is not fc-weapons' own (another pack's, whose art this list cannot name).
static func weapon_groups(ids: Array) -> Array:
	if GSAddonApi.build_level("fc_weapons") < 14 or not ResourceLoader.exists(WEAPON_GROUPS_SCRIPT):
		return ["*"]

	var groups: Script = load(WEAPON_GROUPS_SCRIPT)

	if groups == null:
		return ["*"]

	var core: Array = groups.get_script_constant_map().get("CORE", [])

	for id: Variant in ids:
		if not core.has(StringName(id)) and str(groups.call("group_of", StringName(id))) == "":
			return ["*"]

	return Array(groups.call("groups_for", ids))


func _module_version() -> String:
	return "0.1.0"


func _module_description() -> String:
	return "Deathmatch: match flow, combat, loadouts and spawning."


func _module_author() -> String:
	return "dot"


## Kept so its cvar stays connected.
var _collision: FcCollisionMode = null


func _build_optional() -> void:
	# Everything below this line is optional in the sense that the game runs without it. None of it
	# is optional in the sense that matters: a server with no chat, no rotation and no vote is a
	# server nobody stays on.
	var identified: GSResult = await _build_identity()
	GSLog.result(CHANNEL, "the identity layer", identified)

	var serviced: GSResult = await _build_services()
	GSLog.result(CHANNEL, "chat, voice and moderation", serviced)

	if serviced.ok:
		_build_mod_commands()

	GSLog.result(CHANNEL, "the app customisation", _build_app())

	var mapped := _build_maps()
	GSLog.result(CHANNEL, "the map director", mapped)

	if mapped.ok:
		var voted := _build_vote()
		GSLog.result(CHANNEL, "the vote", voted)


func _keep_horde_heat() -> void:
	# A real server keeps what its monsters learn of each map across restarts. Here and
	# not in FcGame, because every suite builds an FcGame and only a server loads this.
	game.persist_npc_heat = true

	if game.horde != null and game.horde.spawner != null:
		game.horde.heat.persist = game.horde.persist_heat
		# The horde was built before this module loaded, with saving off — so it adopted
		# the map without reading what earlier runs learned. Read it now.
		game.horde.heat.adopt(
			game.map.id if game.map != null else &"", game.horde.spawner.now(), game.horde.spawner
		)


func _module_load() -> GSResult:
	# Before anything reads a weapon table: this server's item settings decide which packs it registers.
	_Content.Roles.serve()
	game = GSRegistry.get_node_service(FcGame.SERVICE) as FcGame

	if game == null:
		# Refusing to load is right: a module that loaded and then did nothing would
		# leave a server that accepts players into a match that does not exist, and
		# the symptom is players who connect and never spawn.
		return GSResult.fail(
			GSError.CODE_STATE,
			"No FcGame is registered. Create one and call setup() before loading "
			+ "this module."
		)

	# This module's _physics_process is the server tick and opens the gate first: from here a
	# respawn, restart or map change heard between ticks waits for it (gs_tick_gate.gd).
	game.tick_gate.armed = true
	# The scene frees the game before the server unloads modules on shutdown: let go of it then, so no per-tick path touches a freed object.
	if not game.tree_exiting.is_connected(_on_game_freed):
		game.tree_exiting.connect(_on_game_freed, 0)

	_bind_commands_and_cvars()

	var ruled := _bind_npc_and_rule_cvars()
	if not ruled.ok:
		return ruled
	_keep_horde_heat()

	# [b]How many players before a round starts, and it has to be an operator's choice.[/b] The
	# default is 2, which is right for a deathmatch and makes a public demonstration server look
	# broken: one person connects, the match sits in WARMUP for ever, nobody spawns.
	_bot_quota = GSBotQuota.install(self, game.config.bot_quota)

	# [b]How the bots play[/b]: gs-bot's `bot_difficulty` (easy, medium, hard, nightmare; medium by
	# default) and every `bot_*` setting it bundles, each overridable.
	var _bot_cvars := GSBotSettings.of(game).bind_cvars(add_cvar, GSConVar.FLAG_NOTIFY, add_command)

	# Through `game.min_players` like the other match cvars (`_add_match_cvars`): written to
	# the live match alone, it was back to the mode's 2 after the first map change, and a
	# one-player server sat in warmup from then on.
	_bind_mode_cvars()

	server.client_disconnected.connect(_on_client_disconnected)
	game.player_killed.connect(_on_player_killed)

	_build_loading()

	var netted := _build_netcode()
	if not netted.ok:
		return netted.wrap("Fatal Contact netcode could not start")

	_place_profiler()
	await _build_optional()

	_follow_hibernation()

	_add_extra_commands()
	_build_query_provider()
	_register_game()
	# After every phase cvar exists: sv_native_tick sets them all, then logs which phases run native.
	var _phases := FcNativePhases.install(self)
	# Last, so every fc_* name exists: the old arena_* names become loud, hidden shims.
	var _renamed := FcRenamedNames.install(self)

	if game.map != null:
		_report_map(String(game.map.id))
		# The boot map never fires map_changed, so its PVS is attached here.
		_attach_visibility(game.map)

	log_info("arena loaded", {"map": game.map.display_name})
	return GSResult.success(null)


## The hook, the commands and the match, rule and rate cvars.
func _bind_commands_and_cvars() -> void:
	hook_post("client_spawn", _on_client_spawn)

	add_command(
		"fc_status", _cmd_status, "Show the match state", GSAdminFlags.GENERIC
	)
	add_command(
		"fc_score", _cmd_score, "Show the scoreboard", ""
	)
	add_command(
		"fc_restart", _cmd_restart, "Restart the match", GSAdminFlags.CHANGEMAP
	)
	add_command(
		"fc_maps", _cmd_maps, "List the maps this server can boot", ""
	)
	add_command(
		"kill", _cmd_kill, "Kill yourself (a suicide: a death on the scoreboard, then the usual respawn)", ""
	)

	_add_match_cvars()

	# B, the loadout menu: `/loadout` and its notice, and the owner's mp_loadout_menu,
	# mp_loadout_allow and mp_loadout_fixed and the mp_loadout_random* dice (gs-loadout's GSLoadoutCommand). Absent on a host
	# whose gs-loadout predates it, and then B says the server did not answer.
	if game.loadout_command != null:
		game.loadout_command.call(&"bind", self)

	_add_movement_cvars()
	_add_tag_cvars()
	_add_radar_cvars()
	_add_drop_cvars()
	_add_gungame_drop_cvars()
	_add_knife_cvars()
	_add_ctf_cvars()
	_add_flag_carry_cvars()
	game.ctf_announced.connect(func(text: String) -> void:
		if services != null:
			services.announce(text))
	_add_jail_cvars()
	_add_spawn_cvars()
	_add_team_spawn_split_cvar()
	FcRespawnCvars.register(self)
	_add_loadout_roll_text_cvar()
	_add_unlag_cvar()
	_add_shot_rewind_cvars()
	_add_stats_report_cvar()
	_add_rank_cvar()
	_add_fire_buffer_cvar()
	_add_avatar_library_cvars()
	_add_bot_think_cvars()
	_add_grenade_cvars()
	var _glass_cvars := game.glass_rules.bind_cvars(add_cvar, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY)
	_add_rate_cvar()
	_add_snapshot_rate_cvar()
	_add_snapshot_workers_cvar()
	FcNetNativeCore.bind_cvar(add_cvar, func() -> GSNetManager: return net)
	_add_net_lagcomp_cvar()
	_add_tick_rate_cvars()
	_add_aoi_cvars()
	if game.config_binder != null:
		game.config_binder.bind_cvars(add_cvar, GSConVar.FLAG_ARCHIVE, console.has_name)
		game.config_binder.bind_commands(add_command)
		game.config_binder.field_changed.connect(_on_config_field)
	var _fl := game.flashlight_conf()
	if game.flashlight_binder != null:
		var _fl_cvars := game.flashlight_binder.bind_cvars(add_cvar, GSConVar.FLAG_ARCHIVE, console.has_name)
		game.flashlight_binder.bind_commands(add_command)
	var _rides := game.start_ride_recording(add_cvar)

	_bind_streak_and_loadout_signals()


## The streak reward cvar and the loadout and streak notices.
func _bind_streak_and_loadout_signals() -> void:
	add_cvar(
		"fc_streak_rewards", "",
		"Kill streak rewards, as streak:reward pairs (heal, armour, haste, empowered, e.g. 3:heal,5:haste,7:empowered); empty (the default) for none",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY
	).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.streak_rewards = FcGame.parse_streak_rewards(new_value)
			log_info("streak rewards changed", {"rewards": new_value})
	)
	game.loadout_rolled.connect(
		func(player_id: int, text: String) -> void:
			var peer := bridge.peer_for_session(player_id) if bridge != null else 0
			if services != null and peer != 0:
				services.notice(peer, text)
	)
	game.streak_reward.connect(
		func(player_id: int, streak: int, reward: String) -> void:
			var who := game.player_for(player_id)
			if services != null:
				services.announce(
					"%s is on a %d kill streak: %s" % [who.display_name if who != null else "?", streak, reward]
				)
	)


## The npc, combat and team-menu cvars.
func _bind_npc_and_rule_cvars() -> GSResult:
	# npc_skill, npc_reaction_scale, npc_reaction_min. Registered whether or not this mode has
	# monsters, so a config that sets them does not fail on a deathmatch map and then not apply when
	# the rotation reaches a horde one.
	game.npc_skill.bind_cvars(add_cvar, GSConVar.FLAG_NOTIFY)

	# Whether shots pass through team-mates: `mp_teammate_passthrough` 0 never, 1 a team-mate
	# holding the muzzle (the default), 2 every team-mate in the line.
	if game.combat != null and game.combat.has_method(&"bind_cvars"):
		var bound: Variant = game.combat.call(
			&"bind_cvars", add_cvar,
			GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED
		)
		_combat_cvars = bound as Array if bound is Array else []
		for cv in _combat_cvars:
			(cv as GSConVar).changed.connect(_reapply_combat_cvars.unbind(2))
		game.map_changed.connect(_reapply_combat_cvars.unbind(1))

	_bind_rule_cvars()
	# Refuses the boot: without the rules a server blocks team mates its clients predict passing.
	var blocked := FcCollisionMode.serve(game, add_cvar, console, self)
	if not blocked.ok:
		return blocked.wrap("Fatal Contact block rules")
	_collision = blocked.value as FcCollisionMode

	# The team menu (period): mp_teamswitch_*, mp_team_names, mp_team_colours, mp_team_max and the `teams` command.
	team_menu = FcTeamMenu.new()
	team_menu.bind(game, add_cvar, self)

	_start_workbench()
	return GSResult.success(null)


## The minimum-players and mode cvars and their commands.
func _bind_mode_cvars() -> void:
	add_cvar(
		"fc_minplayers",
		str(game.match_node.rules.min_players),
		"Players needed before a round starts",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY
	).with_min(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.min_players = maxi(new_value.to_int(), 1)
			_apply_match_limits()
			log_info("minimum players changed", {
				"min_players": game.match_node.rules.min_players
			})
	)

	# **What is being played, on a running server.**  Without this the two modes that are not about
	# killing people are unreachable from a deployment: `FcGame.mode_id` is an export read once
	# at setup, and a vote can offer a mode only where somebody has configured one.
	add_cvar(
		"fc_mode",
		String(game.mode.id),
		"What is being played: %s" % ", ".join(_mode_ids()),
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY
	).with_validator(_validate_mode).changed.connect(
		func(old_value: String, new_value: String) -> void:
			_change_mode(old_value, new_value)
	)

	add_command(
		"fc_modes", _cmd_modes, "What can be played here", ""
	)

	add_command(
		"fc_net", _cmd_net, "Show the netcode's state", ""
	)


# --- Commands --------------------------------------------------------------


func _cmd_restart(ctx: GSCmdContext) -> void:
	# Everybody respawns, so on a server it happens at the top of the next tick (gs_tick_gate.gd).
	game.tick_gate.run(func() -> void: game.start(game.current_tick()))
	ctx.reply("Match restarted.")


func _on_game_freed() -> void:
	if is_instance_valid(game) and game.is_queued_for_deletion():
		game = null
		_Content.Roles.stop_serving()


## sv_profiler_record/stop/status for a dedicated server's console and RCON, and for the solo server process. Null
## where a profiler is already placed in this process (it covers the server too). Idle until a recording starts.
func _place_profiler() -> void:
	var profiler := _Profiler.add(self)
	_Profiler.install_server(profiler)
	FcProfilerContext.install(profiler, game, bridge)

## `fc_respawn_delay_sec` changed on a running match: the rules take it from the next death.
func _on_config_field(key: String, _value: Variant, _source: String) -> void:
	if key != "respawn_delay_sec" or game.match_node == null or game.match_node.rules == null or game.mode == null:
		return
	var sec: float = game.config.respawn_delay_sec
	game.match_node.rules.respawn_delay_sec = sec if sec >= 0.0 else game.mode.rules.respawn_delay_sec

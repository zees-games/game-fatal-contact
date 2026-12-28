extends "fc_module_cmds.gd"

const FcPaths := preload("fc_paths.gd")


const FcEmotePlace := preload("fc_emote_place.gd")
const FcEvents := preload("fc_events.gd")
const GSGameRelevance := preload("res://addons/gs_game/net/gs_game_relevance.gd")
const FcMode := preload("fc_mode.gd")
const FcModule := preload("fc_module.gd")
const FcNetNativeCore := preload("fc_net_native_core.gd")


## The drawn map ballot's notice topic. The client shell draws one menu per topic, and a
## server running several games sends its own `game_ballot` beside this one.
const MAP_BALLOT_TOPIC := &"map_ballot"


## gs-platform's own module, loaded beside this one. A path, because that is what
## [code]GSModuleHost.load_module[/code] takes — see [method _build_identity].
const PLATFORM_MODULE_PATH := "res://addons/gs_platform/gs_platform_module.gd"


## Where the services keep punishments. Empty is gs-moderation's own default,
## `user://moderation.json` — the store a real server enforces.
static var punishments_file: String = ""


## The live tools' commands. See [method _build_mod_commands].
var mod_commands: GSModToolCommands = null


## The authoritative tick. Counted here because the module is what drives it.
var _tick: int = 0

## Set by the sim host's report: each tick's [code]bridge.server_tick[/code] cost in usec, appended here until it reads and clears them.
var keep_tick_costs := false
var tick_costs := PackedInt32Array()


## Binds gs-audio's sv_surf_* cvars with the `surf_*` profile values as their defaults, which every client follows.
func _bind_surf_cvars(flags: int) -> void:
	var values := game.config.surf_values()
	# Before gs-audio 21 the surf cvars have a finite upper bound that clamps; from 21 they are unbounded and a bad value is refused.
	var level := GSAddonApi.build_level("gs_audio")
	if level < 21:
		GSLog.debug(CHANNEL, "gs-audio API %d: sv_surf_* upper bounds are finite (unbounded from 21)" % level)
	for spec: Dictionary in preload("res://addons/gs_game/runtime/gs_game_slide_sounds.gd").surf_cvar_specs():
		var key := String(spec["name"]).trim_prefix("sv_surf_")
		var v: Variant = values.get(key, spec["value"])
		var text := ("1" if v else "0") if v is bool else str(v)
		var cv := add_cvar(String(spec["name"]), text, String(spec["description"]), flags)
		if cv != null:
			cv.with_range(float(spec["min"]), float(spec["max"]))


## Binds the cvars of the game's rule sets (fall, ragdoll, toys, views, spectate, bodies, noblock, feel).
func _bind_rule_cvars() -> void:
	# Replicated where each client draws or predicts under the rule; the rules are the game's, so one bind lasts.
	var replicated := GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED
	# sv_falldamage and its tunables: gs-combat's, on here (not on surf maps); server side, the damage arrives as health.
	var _fall := game.fall_rules.bind_cvars(add_cvar, GSConVar.FLAG_NOTIFY)

	# Dead bodies: gs-player-char's sv_ragdoll* (the server picks each reaction, FcGame.decide_death).
	var _ragdoll_cvars := game.ragdoll_rules.bind_cvars(add_cvar, replicated)
	var _weapon_drop_cvars := game.weapon_drop_rules.bind_cvars(add_cvar, replicated)  # sv_weapon_drop*
	var _use_cvars := game.map_use.bind_cvars(add_cvar, replicated)  # sv_use_*, sv_mover_*, sv_bomb_*

	# The map's toys: gs-props' sv_toys, sv_toys_awake, sv_toys_push.
	var _toy_cvars := game.toy_rules.bind_cvars(add_cvar, replicated)

	# mp_forceview: free view (0), held in first (1) or third (2) person.
	var _view_cvars := game.view_rules.bind_cvars(add_cvar, replicated)

	# mp_killview*: gs-replay's kill view.
	var _killview_cvars := game.killview_rules.bind_cvars(add_cvar, replicated)

	# sv_mobile_*, sv_aim_assist*, sv_autofire*: gs-mobile's touch controls.
	var _mobile_cvars := game.mobile_rules.bind_cvars(add_cvar, replicated)

	# snd_shot_*: gs-audio's GSShotRules (layered shots, room tails).
	var _shot_cvars := game.shot_rules.bind_cvars(add_cvar, replicated)
	var _hurt_cvars := game.hurt_rules.bind_cvars(add_cvar, replicated)
	if game.sway_rules != null:
		var _sway_cvars: Array = game.sway_rules.call(&"bind_cvars", add_cvar, replicated)

	# fc_ambient*: gs-audio's GSAmbienceRules; the directory cvar stays local.
	var _ambient_cvars := game.ambient_rules.bind_cvars(add_cvar, replicated, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY)

	# mp_forcecamera, mp_freeroam, mp_freeroam_speed: gs-spectate's rules (FcClient.toggle_roam).
	var _spectate_cvars := game.spectate_rules.bind_cvars(add_cvar, replicated)

	_bind_surf_cvars(replicated)

	# mp_solidplayers: players and bots stop at each other (1) or pass through (0) (FcGame.solid_hulls_for).
	var _solid_cvars := game.body_rules.bind_cvars(add_cvar, replicated)

	# mp_teamblock, mp_enemyblock, !block / !noblock, mp_playercollision: FcCollisionMode.serve, after this.

	# mp_vm_sway* and friends: fc-weapons' view model feel, drawn on each client.
	var _feel_cvars := game.feel_rules.bind_cvars(add_cvar, replicated)

	# Aim down sights: spread and pace while aimed are predicted, so they cross as one JSON cvar.
	var _ads_cvars := game.ads_rules.bind_cvars(add_cvar, replicated)

	game.combat_feel.ballistics.enabled = true
	game.combat_feel.bind_cvars(add_cvar)
	_name_ballistics()
	game.bind_air_cvars(self)


## The manager, the bridge and the link. [b]The module drives the tick, not the game.[/b] The game's tick has to happen INSIDE gs-net's, between applying each peer's inputs and building the snapshot,
## which is what `FcNetBridge.server_tick` arranges through `FcPlayerNet._net_simulate`. A game ticking itself as well would move everybody twice.
func _build_netcode() -> GSResult:
	net = GSNetManager.new()
	net.name = "Net"
	net.is_server = true
	net.local_peer_id = 1
	net.auto_tick = false
	net.config_file = ""

	net.config = _net_config()
	add_child(net)

	var started := net.setup()

	if not started.ok:
		return started
	# Before the first snapshot: gs-sim's snapshot core, or GDScript (sv_native_snapshots).
	var _native_on := FcNetNativeCore.install(net)

	# net_skip_idle and net_visibility, the switches gs-game's own games get from GSGameNetcode (gs-game 52; by name, so an older host still parses this).
	if GSAddonApi.build_level("gs_game") >= 52:
		(GSGameRelevance as GDScript).call(&"bind_toggles", console, net)

	bridge = FcNetBridge.new()
	bridge.name = "Bridge"
	add_child(bridge)

	var attached := bridge.attach(game, net)

	if not attached.ok:
		return attached
	bridge.air_net().watch()

	# Under the GSServer node, whose name is the first half of the RPC routing. The
	# client parents its copy under `GSClientLink`, which is named to match.
	bridge.open_link(server)

	# The switch a server owner uses to forbid clients' artificial lag; gs-game's module does the same.
	var _latency := net.latency.bind_server_cvar(Callable(self, "add_cvar"), GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED)

	# Who somebody is reaches the match: a figure as they are seated, and the real name
	# and figure once gs-platform has them. See `_wire_identity`.
	_wire_identity()

	# Avatar actions: the relay, and the loadouts the join/leave handlers below tell.
	var avatar := GSGameAvatarActionRelay.serve(net, self, server)
	if not avatar.ok:
		log_warn("avatar actions not served", {"why": avatar.error.message})
	else:
		(avatar.value as GSGameAvatarActionRelay).position_fn = func(peer: int) -> Variant: return FcEmotePlace.of(game, server, peer)

	# The remote workbench's frame (inert until sv_workbench_remote) and the profile rows an admin's edit sends.
	var bench := GSGameWorkbenchRemote.serve(net)
	if not bench.ok:
		log_warn("remote workbench not served", {"why": bench.error.message})
	var wb_runtime: GSProfileRuntime = game.workbench.api.runtime as GSProfileRuntime if game.workbench != null and game.workbench.api != null else null
	if wb_runtime != null:
		profile_link = GSNetProfileLink.attach(net, wb_runtime)
		if bench.ok and game.workbench.serve_remote(net) == null:
			log_warn("remote workbench not bound", {})

	FcMapLayer.attach(game, net)

	# Sealed after every type is registered: a type added later is one the peer was told is absent.
	net.messages.seal()

	# A client whose schema cannot work with this server's is dropped, in words: gs-net only
	# says so and owns no socket (as GSGameNetcode.refuse_peer).
	net.peer_schema_refused.connect(_refuse_peer)

	return net.start()


## The server's gs-net settings, from the game and the rate cvars.
func _net_config() -> GSNetConfig:
	var config := GSNetConfig.new()
	config.tick_rate = game.tick_rate
	config.snapshot_rate = FcGame.snapshot_rate_for(game.tick_rate, snapshot_target())
	config.enable_prediction = true
	# Off: FC rewinds shots with its own ring (fc_game_unlag.gd) and nothing reads gs-net's history; sv_net_lagcomp 1 records it again.
	config.enable_lag_compensation = false
	config.max_entities_per_snapshot = 0  # unlimited: interest management and the mtu bound a snapshot
	# Unlimited: tools/net_probe.gd measured ~6 kB/s steady and ~16 kB/s at a join, so a cap
	# could only hold a packet back (see _add_rate_cvar).
	config.per_client_budget = _cv_maxrate.get_int() if _cv_maxrate != null else 0
	config.per_client_packet_rate = 0
	# From the game, so the client cannot be given a different one. See
	# FcGame.NET_WORLD_EXTENT.
	config.world_extent = FcGame.NET_WORLD_EXTENT
	# Per-peer snapshots on worker threads (sv_snapshot_workers, the same bytes): see default_snapshot_workers.
	config.snapshot_workers = default_snapshot_workers()
	return config


## Content, profiles, avatars and admission.
func _build_identity() -> GSResult:
	identity = FcIdentity.new()
	identity.name = "Identity"
	add_child(identity)

	var ready: GSResult = await identity.setup()

	if not ready.ok:
		remove_child(identity)
		identity.queue_free()
		identity = null
		return ready

	# [b]Loaded by PATH, not by instance, and the hub is found through the registry.[/b] `GSModuleHost.load_module` takes a path and constructs the module itself (that is what lets an operator name a module in a config file),
	# so a pre-built instance with `platform` assigned would be thrown away and a fresh one made with `platform` null.
	# gs-platform's module falls back to `GSRegistry.get_service(GSPlatformHub.SERVICE)` for exactly this, which is why `FcIdentity` registers the hub.
	if server.modules != null and not server.modules.has_module("platform"):
		# Awaited: loading a module runs its `_module_load`, which is allowed to be a
		# coroutine. An un-awaited one returns at its first suspension, and the line
		# below then reads `.ok` off null.
		var loaded_module: GSResult = await server.modules.load_module(
			PLATFORM_MODULE_PATH
		)

		if not loaded_module.ok:
			return loaded_module.wrap("The platform module would not load")

	return GSResult.success(identity)


func _build_services() -> GSResult:
	services = FcServices.new()
	services.name = "Services"
	services.punishments_file = punishments_file

	# Before `setup`, not after. The relay is built inside it, and a client assigned
	# afterwards is a client the relay has already decided it does not have — the same
	# ordering that left gs-server's audit log unopened in every default configuration.
	if identity != null:
		services.backbone = identity.backbone

	add_child(services)

	var ready: GSResult = await services.setup(server, game, bridge.link)

	if not ready.ok:
		remove_child(services)
		services.queue_free()
		services = null
		return ready

	# Voice arrives on the link, is relayed by the router, and goes back out on the
	# link. The bridge is the only file that names both ends, which is why the callable
	# is set here rather than either of them knowing about the other.
	if services.voice != null:
		bridge.voice_relay_fn = services.relay_voice

		# sv_voice_enable and sv_voice_mode: enforced on the router, replicated so a client
		# hides its key. On this module, so they go when it unloads.
		var _voice_cvars := services.voice.bind_cvars(add_cvar, GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED)

	services.command_entered.connect(_on_chat_command)

	return GSResult.success(services)


## The app's avatars settings, earn events, points and store items (fc_app_wiring.gd). Each part
## stays off, logged once, until its operator configures it; a failure here never stops the server.
func _build_app() -> GSResult:
	app_wiring = FcAppWiring.new()
	app_wiring.name = "AppWiring"
	add_child(app_wiring)
	var client: Object = identity.backbone if identity != null else null
	return app_wiring.call(&"setup", game, client)


## noclip, god, slay, bring and the rest, on this server's console and in chat. Through this module as the host, so every one is removed on unload like the module's own commands.
## The handlers are `FcModTools`; the flags, the targets and the immunity rule are gs-moderation's `GSModToolCommands`, and neither names the other.
func _build_mod_commands() -> void:
	if services == null or services.mod_tools == null:
		return

	mod_commands = GSModToolCommands.install(self, services.mod_tools, server)
	mod_commands.alive_fn = func(id: StringName) -> bool:
		var player := game.player_for(String(id).to_int()) if String(id).is_valid_int() else null
		return player != null and player.is_alive()
	mod_commands.team_fn = func(id: StringName) -> String:
		return str(game.team_of(String(id).to_int())) if String(id).is_valid_int() else ""
	mod_commands.items_fn = func() -> PackedStringArray:
		return FcModTools.item_ids(game)
	# Set by name: a gs-moderation from before attachments has none of these, and must still parse.
	mod_commands.set(&"item_name_fn", func(id: String) -> String: return FcModTools.item_name(game, id))
	mod_commands.set(&"attachments_fn", func() -> PackedStringArray: return FcModTools.attachment_ids(game))
	mod_commands.set(&"attachment_name_fn", func(id: String) -> String: return FcModTools.attachment_name(game, id))

	# A new body is a new body: a respawn switches a freeze or a noclip off and puts god
	# back on. `player_spawned` is the match's respawn AND an admin's, because
	# `FcGame.respawn_player` takes the same path.
	if not game.player_spawned.is_connected(_on_player_spawned_for_tools):
		game.player_spawned.connect(_on_player_spawned_for_tools)


func _build_maps() -> GSResult:
	maps = FcMapDirector.new()
	maps.name = "Maps"
	maps.game = game
	# A dedicated server draws nothing, so there is no world node to put meshes in.
	# `FcGame.change_map` has already replaced everything that decides the game.
	maps.world_ref = null
	# The server owner's map list (`cfg/content.yml` -> `GSGameDescriptor.maps`): the
	# combat surf maps this server offers as packs. See `FcMaps.delivered_def`.
	maps.server = server
	add_child(maps)

	var ready := maps.setup()

	if not ready.ok:
		remove_child(maps)
		maps.queue_free()
		maps = null
		return ready

	# The transport. gs-map is deliberately transport-agnostic — it depends on nothing
	# but gs-core — so the host says where a payload goes, one peer at a time.
	maps.sync.send_fn = func(peer: int, payload: Dictionary) -> void:
		if bridge != null and bridge.link != null:
			bridge.link.send_map(peer, payload)

	bridge.map_report_fn = func(peer: int, payload: Dictionary) -> void:
		if maps != null:
			maps.handle(peer, payload)

	# Admitted at READY rather than at the seat: a client builds its world on the default map, and only an admission tells it the one the server is on.
	# Otherwise every client joining after a map change predicted against the wrong level for the whole map (a correction on most frames, walls in the wrong place).
	bridge.peer_ready_fn = func(peer: int) -> void:
		bridge.air_net().signon(peer)
		if maps != null:
			maps.admit_peer(peer)
		if profile_link != null:
			profile_link.peer_joined(peer)
		# It asked while the bridge still held its sends. By name: an older shell's gs-game has no such call.
		var bench := GSGameWorkbenchRemote.of(net)
		if bench != null and bench.has_method(&"peer_ready"):
			bench.call(&"peer_ready", peer)

	maps.map_changed.connect(_on_map_changed)
	maps.map_over.connect(_on_map_over)

	# Which imported combat surf maps the rotation and the vote offer. A server setting
	# rather than a per-player one, written onto the running catalogue in place because
	# the rotation holds it by reference. See `FcMaps.imported_rotation`.
	add_cvar(
		"fc_imported_rotation", FcMaps.imported_rotation,
		"Imported combat surf maps in the rotation: all, none, or ids separated by commas",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY
	).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcMaps.imported_rotation = new_value
			FcMaps.apply_rotation(maps.session.catalogue if maps != null and maps.session != null else null)
			log_info("imported rotation changed", {"rotation": new_value})
	)

	# Which installed maps rotate: cfg/maps.yml, read at boot (the director) and again when
	# this is set.
	add_cvar(
		"sv_map_rotation_file", maps.rotation_file_name,
		"maps.yml: the maps that rotate, in named rotations. Unlisted maps stay installed.",
	).changed.connect(
		func(_old: String, new_value: String) -> void:
			maps.rotation_file_name = new_value.strip_edges()
			var _read := maps.load_rotation()
	)

	# The game scene (FcServer, under `server.games`) forwards `change_to` to this director: a host that changes
	# "the game's map" looks there (gs-server-deploy's `map:` in server.yml / `--map`), and the module is not under it.
	var scene := game.get_parent()
	if scene != null and scene.has_method(&"attach_maps"):
		scene.call(&"attach_maps", maps)

	return GSResult.success(maps)


## Both map clocks follow the server's hibernation: they stop while nobody is here and start again from the top when somebody joins. The vote's is the one that runs; the map director's is the fallback for a server whose vote did not load.
## With hibernation off the vote's own [code]empty_choice[/code] changes the map when the limit runs out on nobody. This module is not on GSGameModule, which does this by itself for the games that are.
func _follow_hibernation() -> void:
	if vote != null and vote.director != null:
		vote.director.follow_hibernation(server)

	if maps != null and maps.session != null:
		maps.session.follow_hibernation(server)


func _build_vote() -> GSResult:
	vote = FcVote.new()
	vote.name = "Vote"
	vote.game = game
	vote.maps = maps
	vote.commands_spec_fn = _rotation_commands
	vote.authoritative = true
	add_child(vote)

	vote.announce_fn = func(line: String) -> void:
		if services != null:
			services.announce(line)
		else:
			server.broadcast_message(line)

	vote.is_admin_fn = func(voter: StringName) -> bool:
		var session := server.session_by_userid(String(voter).to_int())
		# has_permission, not permissions.has: the second misses `root`.
		return session != null and session.has_permission(GSAdminFlags.CHANGEMAP)

	# The drawn ballot, to each playing session with its own voter id — this game's voters
	# are the bare userid — so the client shell marks the player's own choice. Topic
	# `map_ballot`, beside a server's `game_ballot` when both votes are open at once.
	vote.ballot_fn = func(state: Dictionary) -> void:
		for session in server.playing_sessions():
			var data := state.duplicate()
			data["you"] = str(session.userid)
			server.send_notice(session, GSNotice.make(
				&"", "", float(state.get("seconds", -1.0)), MAP_BALLOT_TOPIC, data
			))

	vote.people_fn = func(voter: StringName) -> Dictionary:
		var session := server.session_by_userid(String(voter).to_int())

		if session == null:
			return {}

		var avatar: Variant = session.identity.get("avatar_url") if session.identity != null else ""
		return {"name": session.display_name, "avatar": avatar if avatar is String else ""}

	vote.score_limit_raised.connect(func(_limit: int) -> void:
		if bridge != null:
			bridge.note_score_limit_changed()
	)

	var ready := vote.setup()

	if not ready.ok:
		remove_child(vote)
		vote.queue_free()
		vote = null
		return ready

	vote.change_due.connect(
		func(id: StringName, _choice: GSVoteChoice) -> void:
			log_info("a vote decided what plays next", {"choice": String(id)})
	)

	# The cues and the countdown, to every ready client. Chat carries what the ballot
	# SAYS — that is `announce_fn` above — and cannot carry a sound or a number a HUD
	# counts down, which is why this is an event of its own rather than more chat.
	vote.cue_due.connect(
		func(cue: StringName, seconds_left: int, runoff: bool) -> void:
			if bridge != null:
				bridge.send_event(0, FcEvents.Kind.VOTE, FcEvents.write_vote(
					String(cue), seconds_left, runoff
				))
	)

	return GSResult.success(vote)


## How often the bot count is put right, seconds. Not every tick: adding a player is a
## spawn, a loadout and a JOIN to everybody, and nobody notices a bot arriving a second late.
const BOT_CHECK_SEC := 1.0


var _bot_quota: GSBotQuota = null
var _bot_roster := GSBotRoster.new()
var _since_bot_check := 0.0
var _last_short := -1


## Adds or removes bots until there are as many as the quota wants for the people here. Newest out first, so a person joining takes the place of the bot that came last and the longest-standing bots keep their scores.
## A bot an admin's map change or a mode change took out is simply counted again.
func _keep_bots() -> void:
	if _bot_quota == null or bridge == null or not is_instance_valid(game):
		return

	var humans := _joined.size()
	var slots := server.config.max_players if server != null and server.config != null else -1
	var wanted := _bot_quota.wanted(humans, slots)
	var bots := bridge.bot_ids()

	# Named from gs-bot's pool, never a person's name and never "Bot 3".
	var taken: Array = game.players().map(func(p) -> String: return p.display_name)
	var kept := _bot_roster.keep(wanted, bots,
		func(bot_name: String) -> int: return bridge.add_bot(bot_name),
		func(id: int) -> void: bridge.remove_bot(id),
		taken)
	# The roster stops at the first refusal and says so only at debug; a quota that cannot be met is said once per change.
	if kept.size() < wanted and kept.size() != _last_short:
		GSLog.warn("FcModule", "bot_quota is short: the game refused a bot", {"have": kept.size(), "wanted": wanted})
	_last_short = kept.size() if kept.size() < wanted else -1


## One authoritative tick.
func _physics_process(delta: float) -> void:
	# A freed game (scene torn down before the module unloads) is not null: `!= null` passes on it.
	if not loaded or bridge == null or not is_instance_valid(game):
		return

	_tick += 1
	# The slow-tick dump (the sim host's `--sim_slow_tick`): this whole call, the once-a-second work too, is one tick's record.
	if FcFrameProbe.slow_tick_usec <= 0:
		_server_frame(delta)
		return
	FcFrameProbe.tick_begin()
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	var t_frame := Time.get_ticks_usec()
	_server_frame(delta)
	var spent := Time.get_ticks_usec() - t_frame
	if spent >= FcFrameProbe.slow_tick_usec and slow_tick_report.is_valid():
		slow_tick_report.call(_tick, spent, int(Performance.get_monitor(Performance.OBJECT_COUNT) - objects))


## Where a tick over [member FcFrameProbe.slow_tick_usec] is told (the sim host's dump): tick, usec, objects made.
var slow_tick_report := Callable()


## The tick and what rides on it: the timed server tick, the once-a-second bot count and interest areas, the map and vote clocks.
func _server_frame(delta: float) -> void:
	if loading != null:
		loading.poll_loading()
	if keep_tick_costs:
		var t_tick := Time.get_ticks_usec()
		bridge.server_tick(_tick)
		var _n := tick_costs.push_back(Time.get_ticks_usec() - t_tick)
	else:
		bridge.server_tick(_tick)

	_since_bot_check += delta
	if _since_bot_check >= BOT_CHECK_SEC:
		_since_bot_check = 0.0
		var t_slow := Time.get_ticks_usec()
		_keep_bots()
		FcFrameProbe.add(&"srv_keep_bots", t_slow)
		t_slow = Time.get_ticks_usec()
		_refresh_aoi()
		FcFrameProbe.add(&"srv_aoi", t_slow)
	_log_shot_rewinds(delta)
	# The map clock and the vote clock, from the SIMULATED tick rather than from the frame: a server that stalls should not lose that time off its map, and a test must be able to run an hour of a map in a millisecond.
	# [b]One clock, and it is the vote's when there is a vote.[/b] The map director's `GSMapTimeLimit` and the vote's `GSVoteClock` both ran here from boot and the first to expire won: the director's reached `_on_map_over`
	# and opened a SECOND ballot over a winner already chosen. The map director's clock is the fallback for a server whose vote did not load, the only server that advances it.
	if maps != null and vote == null:
		maps.advance(delta)

	if vote != null:
		vote.advance(delta)

	# The clock, once a second rather than once a state change. `match_state_changed` covers the transitions and nothing covers the time passing INSIDE one,
	# so a client told the state at signon showed a frozen clock for the whole round (this family's most repeated shape: produced on the server and never sent).
	# Once a second because it is displayed to whole seconds; at the tick rate it would be 64 reliable messages a second per client.
	if not is_instance_valid(game):
		return
	if _tick % maxi(game.tick_rate, 1) == 0:
		bridge.announce_match_state()

	_follow_npc_lod(game.horde.spawner if is_instance_valid(game) and game.horde != null else null, delta)


## The NPC level of detail and sense workers follow the `npc_lod*` cvars (gs-game's GSGameNpcLod; all off by default). This module is a GSModule, so it holds the attachment itself.
var _npc_lod: GSGameNpcLod = null


func _follow_npc_lod(spawner: Object, delta: float) -> void:
	if spawner == null or console == null:
		return
	if _npc_lod == null or _npc_lod.spawner != spawner:
		if _npc_lod != null:
			_npc_lod.release()
		_npc_lod = GSGameNpcLod.attach(self, console, spawner, server.config if server != null else null)
	if _npc_lod != null:
		_npc_lod.follow(delta)


## So `changegame`, a vote and the server browser have something to name. Ships inside the build, so `client_scene` stays empty and the signon takes the "you already have it" path
## (an absolute server path there is refused by `GSClientLink`, and signon timed out). What a server browser is told about this game: [b]gs-browser is the client half and has never asked a real `GSServer` anything[/b];
## what a query returns about the GAME comes from providers like this one: what is being played, on what, how far through it is, and whether it is worth joining.
func _build_query_provider() -> void:
	var provider := FcQueryProvider.new()
	provider.module = self
	add_query_provider(provider)


## A [GSQueryProvider] over this module. An inner class because it is one method and
## a reference, and a file for it would be a file about nothing else.
class FcQueryProvider extends GSQueryProvider:
	var module: FcModule = null

	func _provider_name() -> String:
		return "arena"

	func _contribute(snapshot: GSQuerySnapshot) -> void:
		if module == null or module.game == null:
			return

		var game := module.game
		var values := {
			"mode": String(game.mode.id) if game.mode != null else "ffa",
			"mode_name": game.mode.display_name if game.mode != null else "",
			"map": String(game.map.id) if game.map != null else "",
			"score_limit": game.match_node.rules.score_limit,
			"state": GSMatch.State.keys()[game.match_node.state],
			"round": game.match_node.round_number,
			"teams": game.mode.team_count if game.mode != null else 0,
			"monsters": game.horde.count() if game.horde != null else 0,
			"props": game.props.count() if game.props != null else 0,
		}

		if module.maps != null:
			values["next_map"] = module.maps.next_map_hint()
			values["time_left"] = int(module.maps.session.time_limit.remaining)

		if module.vote != null:
			values["voting"] = module.vote.is_voting()
			# The vote's clock is the one that runs when there is a vote; see
			# `_physics_process`. Left out when the vote has none (`rtv_only`,
			# `duration_sec: 0`): a 0 there reads, in a server browser, as a map about to end.
			var clock := GSVoteClockView.state_of(module.vote.director)
			if bool(clock["has_clock"]):
				values["time_left"] = int(clock["seconds_left"])
			else:
				values.erase("time_left")

		snapshot.contribute_game(values)


func _register_game() -> void:
	# A headless server restarts itself for a new version of a delivered pack; GSGameModule's games get this from their base.
	var _updater := GSGameModule.start_auto_update(server)
	if server.games == null or server.games.find_game("arena") != null:
		return

	var descriptor := GSGameDescriptor.new()
	descriptor.game_id = "arena"
	descriptor.display_name = "Zee's Fatal Contact"
	descriptor.scene = FcPaths.rebase(FcPaths.rebase("res://scenes/fc_server.tscn"))

	# [b]`metadata["module"]`, not `descriptor.module`: there is no such property.[/b] Godot refuses a dynamic property on a Resource, so setting it pushed an error on every registration and the descriptor named no module at all,
	# and `changegame arena` would load the scene and no module ("the game loaded but its module did not", a failure this family has shipped before).
	# `metadata` is where a module path goes; gs-server-deploy's host reads it from there.
	descriptor.metadata = {
		"module": FcPaths.rebase(FcPaths.rebase("res://game/fc_module.gd")),
		"kind": "arena",
	}

	server.games.add_game(descriptor)


## Set while a refused mode change is being put back, so the `changed` handler does not run on its own correction. A cvar's `changed` signal fires for every write, including the one that undoes a refusal;
## without this the undo is a second mode change, which fails for the same reason and undoes itself: a stack overflow the first time somebody types a mode that does not exist.
var _reverting_mode: bool = false


## Every mode id, for a cvar's help line and for a refusal that names the alternatives.
static func _mode_ids() -> PackedStringArray:
	var out := PackedStringArray()

	for id in FcModes.ids():
		out.append(String(id))

	return out


## `fc_mode <id>` — what is played. Live, in place on the current map, only when that is safe: no map change underway and the map hosts the mode. Otherwise it is held by the map session and the next map change plays it (`map`, `fc_map`, the rotation, a vote, or the server.yml startup map), on a map that can host it; the rotation then prefers such maps.
## The cvar shows the chosen mode meanwhile. An unknown id never gets here: the cvar's validator refuses it and names the valid ids (`_validate_mode`).
func _change_mode(old_value: String, new_value: String) -> void:
	if _reverting_mode or new_value == old_value:
		return

	var wanted := FcModes.by_id(StringName(new_value))

	if wanted == null:
		# Only a `force_set` skips the validator. Put back rather than left showing a mode the game is not playing.
		GSLog.error("mod." + _module_name(), "no such mode", {"wanted": new_value, "known": ", ".join(_mode_ids())})
		_revert_mode(old_value)
		return

	if maps == null or maps.session == null:
		_change_mode_in_place(old_value, wanted)
		return

	var session := maps.session

	if wanted == game.mode:
		# Back to what is playing: nothing is waiting any more.
		session.pending_mode = null
		return

	session.want_mode(wanted)

	var here: GSMapDef = maps.current if maps.current != null else session.current

	if maps.is_changing() or here == null or not FcMaps.supports_mode(here, wanted):
		log_info("the mode applies at the next map that can host it", {
			"mode": new_value,
			"map": String(here.id) if here != null else "",
			"changing": maps.is_changing(),
		})
		return

	# The change respawns everybody, so on a server it waits for the next tick (gs_tick_gate.gd).
	game.tick_gate.run(func() -> void:
		if session.pending_mode != wanted or maps.is_changing():
			# Superseded by a later fc_mode, or a map change started and plays it.
			return

		var changed := game.change_map(game.map, wanted)

		if not changed.ok:
			log_warn("the mode did not change here; it applies at the next map", {"why": changed.error.message})
			return

		session.pending_mode = null
		session.forget_profile_mode()

		log_info("the mode changed", {
			"mode": new_value,
			"map": String(game.map.id),
			"objectives": String(game.mode.objective_layout),
		}))


## A game with no map director (a bare test game): the mode changes at once, on the mode's preferred map when it names one.
func _change_mode_in_place(old_value: String, wanted: FcMode) -> void:
	var map := game.map

	if wanted.preferred_map != &"" and wanted.preferred_map != map.id:
		var preferred: FcMap = FcMap.by_id(wanted.preferred_map)

		if preferred != null:
			map = preferred

	var target := map
	game.tick_gate.run(func() -> void:
		var changed := game.change_map(target, wanted)

		if not changed.ok:
			log_warn("the mode did not change", {"why": changed.error.message})
			_revert_mode(old_value)
			return

		log_info("the mode changed", {"mode": String(wanted.id), "map": String(game.map.id)}))


## The `fc_mode` validator: an unknown id is refused before anything changes, naming every valid one.
func _validate_mode(value: String) -> GSResult:
	if FcModes.by_id(StringName(value)) != null:
		return GSResult.success(value)

	var known := ", ".join(_mode_ids())
	GSLog.error("mod." + _module_name(), "fc_mode refused an unknown mode", {"wanted": value, "known": known})
	return GSResult.fail(GSError.CODE_INVALID, "fc_mode: no mode '%s'. Valid: %s" % [value, known])


## Put the cvar back to what the game is actually playing. Refused and put back rather than left showing a mode the game is not playing:
## a cvar that reads `koth` on a server running free-for-all is worse than one that refused, because an operator believes it.
func _revert_mode(value: String) -> void:
	_reverting_mode = true
	var _res := server.console.set_cvar("fc_mode", value)
	_reverting_mode = false


## After a rotation profile changed the mode (or put the server's back), the cvar says so, without a second rebuild.
func _follow_mode() -> void:
	if game == null or game.mode == null or server == null or server.console == null:
		return
	# A mode fc_mode chose that is still waiting for a map that can host it stays shown: it is what comes next.
	var showing := game.mode
	if maps != null and maps.session != null and maps.session.pending_mode != null:
		showing = maps.session.pending_mode
	var cv := server.console.find_cvar("fc_mode")
	if cv != null and cv.get_string() != String(showing.id):
		_revert_mode(String(showing.id))


## `sv_ballistics_enabled`, the name operators and the start menu use, and gs-weapon's replicated `sv_ballistics` are one
## switch: setting either sets the other.
func _name_ballistics() -> void:
	add_cvar("sv_ballistics_enabled", "1", "1: bullets take time to arrive, drop and drift in the wind; 0: guns hit at once, as before", GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY)
	# Bound names, not the cvars: two cvars holding each other are never freed.
	for pair: Array in [["sv_ballistics_enabled", "sv_ballistics"], ["sv_ballistics", "sv_ballistics_enabled"]]:
		console.find_cvar(pair[0]).changed.connect(_match_cvar.bind(pair[1]))
	_match_cvar("", console.find_cvar("sv_ballistics_enabled").get_string(), "sv_ballistics")


func _match_cvar(_old: String, value: String, other: String) -> void:
	var cv: GSConVar = console.find_cvar(other)
	if cv != null and cv.get_string() != value:
		cv.force_set(value)

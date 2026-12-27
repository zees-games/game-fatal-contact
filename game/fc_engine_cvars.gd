## The engine switches among the server cvars: the bots' and motors' native and threaded paths, the hull grid
## and the bots' PVS pre-cull. Base of fc_module_cvars.gd, split out for the size gate.
extends "fc_radar_cvars.gd"

const FcPlayer := preload("fc_player.gd")
const FcBotThreads := preload("fc_bot_threads.gd")
const FcBotSpacing := preload("fc_bot_spacing.gd")
const FcSimPool := preload("fc_sim_pool.gd")
const FcPlayerStack := preload("fc_player_stack.gd")
const FcHullGrid := preload("fc_hull_grid.gd")
const FcHullNear := preload("fc_hull_near.gd")
const FcHullRows := preload("fc_hull_rows.gd")
const FcNativeTick := preload("fc_native_tick.gd")
const FcActivityLane := preload("fc_activity_lane.gd")
const FcRosterFill := preload("fc_roster_fill.gd")
const FcRosterLeave := preload("fc_roster_leave.gd")
const FcPostHeadPass := preload("fc_post_head_pass.gd")
const FcLanePass := preload("fc_lane_pass.gd")
const FcNativeVitals := preload("fc_native_vitals.gd")
const FcSettledPass := preload("fc_settled_pass.gd")
const FcSpreadPass := preload("fc_spread_pass.gd")
const FcWalkSpans := preload("fc_walk_spans.gd")
const FcWalkHeld := preload("fc_walk_held.gd")
const FcContent := preload("fc_content.gd")
const FcBotPvs := preload("fc_bot_pvs.gd")
const FcTraceMirror := preload("fc_trace_mirror.gd")
const FcSpawnPick := preload("fc_spawn_pick.gd")
const FcWeaponTickCvars := preload("fc_weapon_tick_cvars.gd")
const FcWeaponDropWiring := preload("fc_weapon_drop_wiring.gd")
const FcNewerApi := preload("fc_newer_api.gd")


## The native/threaded switches of the bot and motor engines.
func _add_bot_engine_cvars() -> void:
	add_cvar("bot_threads", str(FcBotThreads.threads),
		"Threads that run the bots' brains in parallel (the main thread is one); 0 thinks one bot after another on the main thread",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(64.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotThreads.threads = maxi(0, int(new_value.to_float())))
	_add_sim_pool_cvars()
	add_cvar("bot_spacing", str(FcBotSpacing.radius),
		"Metres: a bot with a team mate closer than this steers away from it (team mates pass through each other, mp_teamblock 0). 0: off.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotSpacing.radius = new_value.to_float())
	# GameSpice Game's switches for the addons' own fast paths (bot_native*, motor_native*, ragdoll_native, net_pack_native);
	# motor_native_tick reads FcPlayerStack._static_init's default, on.
	var _native := GSGameNativeCvars.register(add_cvar)
	_add_motor_engine_cvars()


## The controller's direct-read switch, the server's batched snapshot submit and the client's carry check.
func _add_motor_engine_cvars() -> void:
	# By name: a no-op against a gs-net older than API 29 or a gs-sim core without submit_peers_interest.
	add_cvar("sv_net_submit_batch", "0" if (GSNetConfig as Script).get(&"native_submit_batch") == false else "1",
		"1: the server hands every peer's snapshot build to gs-sim's net core in one call per snapshot (the same bytes); 0: one call per peer. Without the library it is script either way",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSNetConfig as Script).set(&"native_submit_batch", new_value.to_float() >= 0.5))
	# The controller's direct reads: FcPlayer.body_delta's state columns and, by name (gs-player-controller 44),
	# GSFpsController.direct_getters for its collider sizing. A no-op on builds without either.
	add_cvar("ctl_native", "1" if FcPlayer.body_cols else "0",
		"1: each player's controller reads its packed state columns and engine getters directly (the same values; cheaper per player per tick); 0: through the properties",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			var on := new_value.to_float() >= 0.5
			FcPlayer.body_cols = on and GSAddonApi.build_level("gs_player_controller") >= 36
			(GSFpsController as Script).set(&"direct_getters", on))

	add_cvar("net_carry_fast", "1" if FcContent.carry_fast else "0",
		"1: a client checks its own carried weapons against the received set in one pass, and not at all while its arsenal is unchanged since the set last matched (the same arsenal either way); 0: the full give/take pass every frame",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcContent.carry_fast = new_value.to_float() >= 0.5)


## gs-sim's pool of helper threads, which its parallel batches (bot perception, motors, snapshots) share; see [FcSimPool].
func _add_sim_pool_cvars() -> void:
	add_cvar("sv_native_pool_threads", str(FcSimPool.threads),
		"Most threads a gs-sim batch runs on, the calling one included (0 every hardware thread; 1 every batch on its caller). Needs a gs-sim with GSSimPool; an older one ignores it",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcSimPool.threads = maxi(0, int(new_value.to_float()))
			FcSimPool.apply())
	add_cvar("sv_native_pool_spin_usec", str(FcSimPool.spin_usec),
		"Microseconds an idle gs-sim helper spins before it sleeps, so a batch soon after the last finds it awake (0 sleeps at once, the default). Needs a gs-sim with GSSimPool; an older one ignores it",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcSimPool.spin_usec = maxi(0, int(new_value.to_float()))
			FcSimPool.apply())


## Which players finish their turns in runs of one gs-sim call.
func _add_walk_cvars() -> void:
	add_cvar("sv_native_walk", "1" if FcWalkSpans.enabled else "0",
		"1: neighbouring settled players finish their turns in one gs-sim call instead of a hook each (same states to the bit); 0: row by row",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkSpans.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_walk_held", "1" if FcWalkHeld.enabled else "0",
		"1: after a player whose motor script runs (a client's), the roster's gs-sim passes are asked for the players behind him (same states to the bit); 0: those are walked one by one",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkHeld.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_walk_quiet", "1" if FcWalkSpans.quiet_enabled else "0",
		"1: sv_native_walk's runs also take players quiet in all but an idle or cooling weapon (same states to the bit); 0: they are walked one by one",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkSpans.quiet_enabled = new_value.to_float() >= 0.5)


## The batched players' loop passes that answer the whole roster in one gs-sim call (activity, body gates, rows fill, post head).
func _add_players_pass_cvars() -> void:
	add_cvar("sv_native_activity", "1" if FcActivityLane.enabled else "0",
		"1: the batched players' loop notes the roster's activity in one gs-sim call, handed to the score records when the idle check reads them (same idle kicks and records); 0: GSMatch.note_activity per player per tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcActivityLane.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_post_head", "1" if FcPostHeadPass.enabled else "0",
		"1: the batched players' loop answers every motor row's volume skip and hitbox scale in one gs-sim call (same states to the bit); 0: per player in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPostHeadPass.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_weapon_lanes", "1" if FcLanePass.enabled else "0",
		"1: gs-sim answers every player's weapon lane (idle, cooling, full tick) in one call from its resident rows (same states to the bit); 0: per player in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcLanePass.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_weapon_spread", "1" if FcSpreadPass.enabled else "0",
		"1: a resting weapon's spread state lives in gs-sim and ticks there in one call (same states to the bit); 0: each idle weapon joins the batch every tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcSpreadPass.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_settled", "1" if FcSettledPass.enabled else "0",
		"1: one gs-sim call finds the players whose weapon rests or cools and whose body is near nothing, and their turns make no further asks (same states to the bit); 0: every player's whole turn",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcSettledPass.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_turns", "1" if FcSettledPass.turns_enabled else "0",
		"1: the same gs-sim call finds the players whose body is near nothing while the weapon is busy, and their turns skip the head's and tail's asks (same states to the bit); 0: script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcSettledPass.turns_enabled = new_value.to_float() >= 0.5)
	_add_walk_cvars()
	add_cvar("sv_native_vitals", "1" if FcNativeVitals.enabled else "0",
		"1: gs-sim owns each player's health regeneration and steps it on the ticks it is due (same health to the bit); 0: GSHealth.tick every tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcNativeVitals.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_fire", "1",
		"1: a hitscan use's cones, recoil, pellets and bloom come from one gs-sim call (same shots to the bit); 0: the four calls it replaces",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			# By name: a gs-weapon older than level 85 has no such switch, and the write does nothing there.
			FcNewerApi.script_of(&"GSWeaponHitscan").set(&"native_fire", new_value.to_float() >= 0.5))
	add_cvar("sv_native_weapon_clock", "1",
		"1: gs-sim counts a cooling weapon's held trigger while its spread state is lent, and script runs only the ticks something is due (same weapon to the bit); 0: script counts every tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			# By name: a gs-weapon older than level 86 has no such switch, and the write does nothing there.
			FcNewerApi.script_of(&"GSWeaponArsenal").set(&"clock_loans", new_value.to_float() >= 0.5))
	add_cvar("fc_post_head_script_rows", "1" if FcPlayer.head_script_rows else "0",
		"1: a post-head row gs-sim did not answer (the body sat the tick out) takes the same fast head from the script's skip test (same states to the bit); 0: the script's whole head",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.head_script_rows = new_value.to_float() >= 0.5)


## The players call's loops over the roster that gs-sim walks itself.
func _add_roster_cvars() -> void:
	add_cvar("sv_native_fill", "1" if FcRosterFill.enabled else "0",
		"1: gs-sim walks the roster at the start of the players call and script runs only for inputs with a key down or something pending (same states to the bit); 0: script walks it",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcRosterFill.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_leave", "1" if FcRosterLeave.enabled else "0",
		"1: with sv_native_walk_leave, gs-sim writes what a span of settled and quiet turns leaves on its players (same states to the bit); 0: script writes it",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcRosterLeave.enabled = new_value.to_float() >= 0.5)


## The players' hull grid (its fast, native and batched gathers) and the bots' PVS sight pre-cull.
func _add_hull_and_pvs_cvars() -> void:
	_add_players_pass_cvars()
	add_cvar("fc_hull_grid", "1" if FcHullGrid.enabled else "0",
		"1: players' standing hulls are found through a grid filed once per tick (same hulls, cheaper above 12 players); 0: scan the whole roster per bot",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcHullGrid.enabled = new_value.to_float() >= 0.5)
	add_cvar("fc_hull_scan", "1" if FcHullGrid.scan_inline else "0",
		"1: a hull gather with no grid filed (client prediction and replays) tests distances in one inlined loop (same hulls); 0: one call per roster player",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcHullGrid.scan_inline = new_value.to_float() >= 0.5)
	add_cvar("fc_demo_flush_gate", "1" if FcHullGrid.demo_flush_gate else "0",
		"1: the batched loop keeps idle weapon ticks waiting for one gs-sim call past the demo statistics' turn when they read nothing of that player (bots, or not recording); 0: flush before every turn",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcHullGrid.demo_flush_gate = new_value.to_float() >= 0.5)
	add_cvar("fc_hull_fast", "1" if FcHullGrid.fast else "0",
		"1: the hull gather tests the grid's candidates in one hoisted loop (same hulls); 0: one call per candidate",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcHullGrid.fast = new_value.to_float() >= 0.5)
	add_cvar("fc_hull_native", "1" if FcHullGrid.native else "0",
		"1: with fc_hull_fast, a mover that is not lag-compensated gathers its hulls in gs-sim (same hulls, no script call per player); 0: by script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcHullGrid.native = new_value.to_float() >= 0.5)
	add_cvar("fc_hull_grid_native", "1" if FcHullGrid.grid_native else "0",
		"1: with fc_hull_native, the players are filed in gs-sim's hull world cells (same hulls, one call a turn); 0: by script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcHullGrid.grid_native = new_value.to_float() >= 0.5)
	_add_motor_tick_cvars()
	add_cvar("fc_bot_pvs", "1" if FcBotPvs.enabled else "0",
		"1: a bot's sight ray is skipped where the map's PVS rules the pair out (same answers: those rays come back blocked); 0: every ray is cast",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotPvs.enabled = new_value.to_float() >= 0.5)
	add_cvar("fc_bot_pvs_native", "1" if FcBotPvs.native else "0",
		"1: with fc_bot_pvs, gs-sim asks the PVS where its library has it (bit for bit with the script), else no pre-cull; 0: the script set (slower than none)",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotPvs.native = new_value.to_float() >= 0.5)
	add_cvar("fc_spawn_native", "1" if FcSpawnPick.native else "0",
		"1: the spawn occupancy count and gs-spawn's scatter pick run in gs-sim where its library has GSSimSpawnPick; 0: the script, to the same sites",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcSpawnPick.set_native(new_value.to_float() >= 0.5))
	FcWeaponTickCvars.add_to(self)
	add_cvar("fc_mechanics_native", "1" if FcPlayer.mechanics_native else "0",
		"1: the batched tick asks gs-sim (GSSimVolumes, one call) which players are clear of every map volume and skips their pushes, ladders, water and pits; 0: gs-sim runs them for every player (the same states)",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.mechanics_native = new_value.to_float() >= 0.5)
	add_cvar("fc_drop_idle_skip", "1" if FcWeaponDropWiring.idle_keys_skip else "0",
		"1: a player with no drop or use key down this tick or last only runs the auto pickup (its key holds are idle); 0: both keys step anyway",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWeaponDropWiring.idle_keys_skip = new_value.to_float() >= 0.5)
	add_cvar("fc_drop_input_fast", "1" if FcWeaponDropWiring.input_fast else "0",
		"1: a player with no drop or use key down, no retry pending and nothing to auto pick up skips the drop wiring's untyped reads (same key tables, same result); 0: every player runs the wiring",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWeaponDropWiring.input_fast = new_value.to_float() >= 0.5)
	_add_use_key_cvars()
	add_cvar("sv_trace_mirror", "1" if FcTraceMirror.enabled else "0",
		"1: every player's native motor (server and predicting client) asks gs-sim's collision mirror of the map's static world (GSSimTraceMirror) for its casts, rests and overlaps instead of the physics space; 0: the space answers",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcTraceMirror.enabled = new_value.to_float() >= 0.5)
	add_cvar("fc_bot_pvs_verify", "1" if FcBotPvs.verify else "0",
		"1: every sight the PVS rules out is cast anyway and every native ask is put to the script too, disagreements counted (a check, not for play)",
		0).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotPvs.verify = new_value.to_float() >= 0.5)


## The players' batched motors, their edge table and the native player tick (split out of the hull cvars for length).
## The use key over a dropped weapon: the press retry and the tap on the gun already carried.
func _add_use_key_cvars() -> void:
	add_cvar("fc_use_retry_sec", str(FcWeaponDropWiring.use_retry_sec),
		"Seconds after a use press that found no weapon to take (the drop still in its pickup delay, still rolling, or a late look) in which the server tries the same press again each tick, so one tap takes the weapon; 0 = a press is judged on its one tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(5.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWeaponDropWiring.use_retry_sec = new_value.to_float())
	add_cvar("fc_use_tap_full", "1" if FcWeaponDropWiring.tap_replaces_full else "0",
		"1: a use tap on the gun already carried, when none of its rounds fit, takes that gun (the prompt reads Replace); 0: only a hold takes it",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWeaponDropWiring.tap_replaces_full = new_value.to_float() >= 0.5)


func _add_motor_tick_cvars() -> void:
	add_cvar("fc_motor_batch", "1" if FcHullGrid.batch else "0",
		"1: with fc_hull_native, gs-sim ticks the players' motors in runs of one call a game tick (same states); 0: one call per player",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcHullGrid.batch = new_value.to_float() >= 0.5)
	add_cvar("fc_tick_events", "0" if not FcHullGrid.events else ("2" if GSFpsTickEvents.native_enabled else "1"),
		"2: with fc_motor_batch, the players' motor edges are one table gs-sim derives after the loop; 1: the same table derived by script; 0: each player's edges inside its own tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(2.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			var level := new_value.to_float()
			FcHullGrid.events = level >= 0.5
			GSFpsTickEvents.native_enabled = level >= 1.5)
	add_cvar("sv_native_motor_state", "1" if GSFpsMotorBatch.native_state else "0",
		"1: with fc_motor_batch, each player's motor state stays in gs-sim across ticks, only script writes are sent, and gs-sim's server tick steps the player table once a tick (same states); 0: the script loop alone, every column sent each tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			GSFpsMotorBatch.native_state = new_value.to_float() >= 0.5
			FcNativeTick.enabled = GSFpsMotorBatch.native_state)
	add_cvar("sv_native_players", "1" if FcNativeTick.players else "0",
		"1: with fc_motor_batch and fc_tick_events, every player's controller tick is one gs-player-controller call (same states and edges); 0: the players' loop's own two passes",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcNativeTick.players = new_value.to_float() >= 0.5)


## The hitscan rewind's knobs: `sv_shot_bracket_max_span`, `sv_shot_ease_max` and `sv_shot_rewind_log_sec` (server), `cl_shot_view_cone_deg` (client); see [member FcGame.shot_bracket_max_span].
func _add_shot_rewind_cvars() -> void:
	add_cvar("sv_shot_bracket_max_span", str(game.shot_bracket_max_span),
		"Widest snapshot pair, in ticks, a hitscan shot is rewound across as the shooter drew it; wider is refused to the ring (0 no limit)",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.shot_bracket_max_span = new_value.to_int()
			log_info("shot bracket span limit changed", {"ticks": game.shot_bracket_max_span}))
	add_cvar("sv_shot_ease_max", str(game.shot_ease_max),
		"Largest resume ease, in metres, a shot may say it drew a target off its samples by; larger is refused (0 no limit)",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.shot_ease_max = new_value.to_float()
			log_info("shot ease limit changed", {"m": game.shot_ease_max}))
	add_cvar("sv_shot_rewind_log_sec", str(game.shot_rewind_log_sec),
		"Seconds between log lines of how hitscan rewinds stood their targets, when a fallback grew (0 never)",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.shot_rewind_log_sec = new_value.to_float()
			log_info("shot rewind log period changed", {"sec": game.shot_rewind_log_sec}))
	add_cvar("sv_native_shots", str(game.native_shots),
		"1 walks hitscan pellets natively (GameSpice Sim GSSimShots), 0 runs the script tracer",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.native_shots = new_value.to_int()
			game.apply_native_shots()
			log_info("native shots changed", {"on": game.native_shots}))
	add_cvar("sv_shot_debug", "1" if game.shot_debug else "0",
		"Logs one line per human hitscan shot: its ray, the nearest rewound target and who was hit (0 off)",
		GSConVar.FLAG_NOTIFY).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.shot_debug = new_value.to_int() != 0)
	add_cvar("cl_shot_view_cone_deg", str(game.shot_view_cone_deg),
		"Degrees off the aim within which a shot names a target's own snapshot pair to the server (0 every target)",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.shot_view_cone_deg = new_value.to_float()
			log_info("shot view cone changed", {"deg": game.shot_view_cone_deg}))


func _add_hull_near_cvar() -> void:
	add_cvar("cl_hull_near", "1" if FcHullNear.enabled else "0",
		"1: a client's hull gather asks gs-net's interpolator (gs-sim) which players can be near and tests only those (same hulls); 0, or an older library: the whole roster in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcHullNear.enabled = new_value.to_float() >= 0.5)
	add_cvar("cl_hull_rows", "1" if FcHullRows.enabled else "0",
		"1: gs-sim makes the hulls of the players cl_hull_near names in one call; 0, or an older library: each in script (same hulls)",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcHullRows.enabled = new_value.to_float() >= 0.5)

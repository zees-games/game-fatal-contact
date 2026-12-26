## The engine switches among the server cvars: the bots' and motors' native and threaded paths, the hull grid
## and the bots' PVS pre-cull. Base of fc_module_cvars.gd, split out for the size gate.
extends "fc_radar_cvars.gd"

const FcPlayer := preload("fc_player.gd")
const FcBotBrain := preload("fc_bot_brain.gd")
const FcBotThreads := preload("fc_bot_threads.gd")
const FcBotSpacing := preload("fc_bot_spacing.gd")
const FcSimPool := preload("fc_sim_pool.gd")
const FcPlayerStack := preload("fc_player_stack.gd")
const FcHullGrid := preload("fc_hull_grid.gd")
const FcHullNear := preload("fc_hull_near.gd")
const FcHullRows := preload("fc_hull_rows.gd")
const FcNetUnsent := preload("fc_net_unsent.gd")
const FcNativeTick := preload("fc_native_tick.gd")
const FcActivityLane := preload("fc_activity_lane.gd")
const FcPlayerPass := preload("fc_player_pass.gd")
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
const FcBotRows := preload("fc_bot_rows.gd")
const FcBotArms := preload("fc_bot_arms.gd")
const FcBotContacts := preload("fc_bot_contacts.gd")
const FcBots := preload("fc_bots.gd")
const FcBotThinkAll := preload("fc_bot_think_all.gd")
const FcBotThinkMt := preload("fc_bot_think_mt.gd")
const FcSpawnPick := preload("fc_spawn_pick.gd")
const FcWeaponTickCvars := preload("fc_weapon_tick_cvars.gd")
const FcWeaponDropWiring := preload("fc_weapon_drop_wiring.gd")
const FcNewerApi := preload("fc_newer_api.gd")


## The native/threaded switches of the bot and motor engines.
func _add_bot_engine_cvars() -> void:
	add_cvar("bot_fast_sense", "1" if FcBotBrain.fast_sense else "0",
		"1: bots scan candidates by squared distance and cone cosine (same result, cheaper); 0: gs-bot's stock scan",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotBrain.fast_sense = new_value.to_float() >= 0.5)
	add_cvar("bot_threads", str(FcBotThreads.threads),
		"Threads that run the bots' brains in parallel (the main thread is one); 0 thinks one bot after another on the main thread",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(64.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotThreads.threads = maxi(0, int(new_value.to_float())))
	_add_sim_pool_cvars()
	# On by default (FcPlayerStack._static_init): with a gs-sim whose mind is worker_safe, native brains
	# stay native on bot_threads workers (gs-bot API 34 par_ready), and a 64-player sim host on staging02 spends
	# ~0.25 ms/tick less on bot_brain (nightly simhost-bot-native-glue-1). An older library thinks in script there.
	add_cvar("bot_spacing", str(FcBotSpacing.radius),
		"Metres: a bot with a team mate closer than this steers away from it (team mates pass through each other, mp_teamblock 0). 0: off.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotSpacing.radius = new_value.to_float())
	add_cvar("bot_native_brain", "1",
		"1: the bots' aim, fight step and perception run in gs-sim when its library has the bot mind (the same decisions to the bit, cheaper; on bot_threads workers too with a worker-safe library); 0: in script. Takes effect for bots added after the change",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayerStack.set_brain_native(new_value.to_float() >= 0.5))
	add_cvar("bot_native_think", "1",
		"1: the bots' world hands gs-sim's sight scan its contact table, filled while the contacts are built (gs-bot 37; the same answers, one walk of the contacts fewer per tick), every bot hands out one pair of commands of its own, overwritten every tick, and the movement tricks run in gs-sim (gs-bot 39, the same choices); 0: gs-bot packs the contacts itself, every tick makes new commands and runs the tricks in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotRows.set_native_think(new_value.to_float() >= 0.5))
	_add_bot_mind_cvars()
	_add_bot_contact_cvars()
	# GameSpice Game's switches for the addons' own fast paths (bot_native*, motor_native*, ragdoll_native, net_pack_native);
	# motor_native_tick reads FcPlayerStack._static_init's default, on.
	var _native := GSGameNativeCvars.register(add_cvar)
	_add_motor_engine_cvars()


## The bots' memory and what they do with it in gs-sim's mind. Set by name: an older gs-bot has no such switch.
func _add_bot_mind_cvars() -> void:
	add_cvar("bot_native_sense", "1",
		"1: a bot notices pain, sees and hears in one gs-sim call, on the memory of its target the bot mind keeps (gs-bot 66 and GSSimBotMind.sense; the same choices and draws); 0, or without them: the separate steps",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_sense", new_value.to_float() >= 0.5))
	add_cvar("bot_native_recall", "1",
		"1: a bot with nobody in sight searches, listens and picks its next waypoint in gs-sim (gs-bot 67 and GSSimBotMind.recall, with bot_native_sense on; the same choices and draws); 0, or without them: in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_recall", new_value.to_float() >= 0.5))
	add_cvar("bot_native_roam", "1",
		"Bots hold their goal's post, walk their route and find a hunt's nearest enemy in Rust (GSSimBotMind.roam) when gs_sim has it and bot_native_act is on. 0: in script, the same steps.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_roam", new_value.to_float() >= 0.5))
	add_cvar("bot_native_style", "1",
		"Bots play their style (cover, peeks, vantage points, rushes) natively, with bot_native_sense and bot_native_act on. 0: in script, the same steps.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_style", new_value.to_float() >= 0.5))
	add_cvar("bot_native_calm", "1",
		"Bots with nobody in sight choose what to do and do it in one native call, with bot_native_style, bot_native_recall and bot_native_roam on. 0: script chooses, the same steps.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_calm", new_value.to_float() >= 0.5))
	add_cvar("bot_native_fight", "1",
		"Bots with an enemy in sight aim, fire and move in one native call that keeps their settings, a flag carrier and an attacker included. 0: the older native step where it can, else script, the same fight.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_fight", new_value.to_float() >= 0.5))
	add_cvar("bot_native_goal", "1",
		"Bots plan their goal and ride a ladder natively. 0: in script, the same goals and rides.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_goal", new_value.to_float() >= 0.5))
	add_cvar("bot_native_body", "1",
		"Bots choose, move, do tricks and free themselves in one native call a think. 0: one call a step, the same intents.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_body", new_value.to_float() >= 0.5))
	add_cvar("bot_native_walk", "1",
		"Bots ask for their routes and rides in the native mind. 0: script asks and passes the corners, the same way.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_walk", new_value.to_float() >= 0.5))
	add_cvar("bot_native_fetch", "1",
		"Bots go for weapons on the floor in the native mind. 0: script looks and walks, the same way.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotBrain as Script).set(&"native_fetch", new_value.to_float() >= 0.5))
	add_cvar("bot_native_solver", "1",
		"Bots with an aim solver fight in the native mind, which asks it for the lead. 0: script does, the same way.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotAim as Script).set(&"native_solver", new_value.to_float() >= 0.5))
	add_cvar("bot_native_mlp", "1",
		"1: a learned policy's net (GSBotMlp) runs its forward pass in gs-sim (GSSimBotMlp) when the library has it; 0, or without it: in script (the same answers)",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			(GSBotMlp as Script).set(&"native", new_value.to_float() >= 0.5))


## The bots' main-thread refresh in gs-sim: the contact build, its table and the threaded perceive pass.
func _add_bot_contact_cvars() -> void:
	add_cvar("bot_native_refresh", "1",
		"1: the bots' main-thread refresh runs in gs-sim where its library has it: the contacts (with bot_native_contacts) and the hearing (GSSimBotContacts, GSSimBotMind.hear; the same match to the bit, warned once when a half is missing); 0: both in script, whatever bot_native_contacts says",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.set_native_refresh(new_value.to_float() >= 0.5))
	add_cvar("bot_native_contacts", "1",
		"1: the bots' worlds build their contacts and sight rows in gs-sim when its library has them (GSSimBotContacts; the same contacts to the bit, one call a tick); 0, or without the library: the script loop",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.enabled = new_value.to_float() >= 0.5)
	add_cvar("bot_native_contacts_delta", "1",
		"1: gs-sim's contact build writes the fields a player keeps from tick to tick (heights, alive, team, motion flags, health) only when they change (GSSimBotContacts.fill_changed; the same contacts to the bit, fewer property writes); 0: every field every tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.delta = new_value.to_float() >= 0.5)
	add_cvar("bot_native_contact_arms", "1",
		"1: gs-sim's contact build also writes each contact's weapon in hand (weapon_class, magazine) from interned classes, one call a tick (GSSimBotContacts.fill_arms; the same values to the bit); 0, or a gs-sim without fill_arms: one script call and two writes per player",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.arms = new_value.to_float() >= 0.5)
	add_cvar("bot_contact_table", "1",
		"1: gs-sim fills the bots' contacts as one packed table (GSBotContactTable, gs-bot 44; the same decisions, a contact object written only when read); 0, or a gs-sim without fill_table: it writes every contact object every tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.table = new_value.to_float() >= 0.5
			GSBotWorld.table_enabled = FcBotContacts.table)
	add_cvar("bot_native_resident", "1",
		"1: with bot_contact_table on, gs-sim keeps the bots' contact table from tick to tick and works out only the rows whose record changed, and a weapon row whose arsenal revision and slot in hand did not move keeps its loadout (GSSimBotContacts.fill_resident; the same table to the bit, headless_sb_begin_parity); 0, or a gs-sim without fill_resident: a fresh table and every weapon row every tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.resident = new_value.to_float() >= 0.5)
	add_cvar("bot_native_gather", "1",
		"1: with bot_native_resident and bot_native_contact_arms on, gs-sim reads every player's record (head and state columns) and the weapon rows that moved in one call a tick (GSSimBotContacts.gather; the same table and weapons to the bit, headless_sb_begin_parity); 0, or a gs-sim without gather: the script loop gathers them",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.gather = new_value.to_float() >= 0.5)
	add_cvar("bot_native_proj", "1",
		"1: with bot_native_gather on, the bots' worlds work out each player's shot speed again only for the weapon rows gs-sim's gather found moved (the same speeds, headless_sb_begin_parity); 0: every player's gun is read every tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.proj_moved = new_value.to_float() >= 0.5)
	add_cvar("bot_near_when_read", "1",
		"1: the bots' near cells are built only on the ticks a bot asks for them (staggered thinking without think tiers; the same decisions, headless_bot_state); 0: every tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBots.near_when_read = new_value.to_float() >= 0.5)
	add_cvar("bot_native_tier_rows", "1",
		"1: with bot_contact_table on, gs-sim reads the think tiers' rows (the live people's eyes and views, the live bots' places) off the table it holds, one call a tick (GSSimBotContacts.world_rows; the same rows to the bit, headless_bot_state); 0, or a gs-sim without world_rows: the script walks the table",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.native_tiers = new_value.to_float() >= 0.5)
	add_cvar("bot_typed_loadout", "1",
		"1: a bot world reads a moved arsenal's loadout through this game's typed weapon fields (FcBotArms; the same loadout to the bit, headless_bot_state); 0: through gs-bot's generic reader, which asks every value by name",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotArms.enabled = new_value.to_float() >= 0.5)
	add_cvar("bot_native_setup", "1",
		"1: with bot_contact_table on, the thinking bots' views are written, recoil-turned and teleport-tested in one gs-sim call a tick after their brains and objectives are set (GSSimBotContacts.setup_views; the same views and flags to the bit, headless_sb_begin_parity); 0, or a gs-sim without setup_views: each bot in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotContacts.setup = new_value.to_float() >= 0.5)
	add_cvar("bot_native_think_all", "1",
		"1: every bot senses and decides in one gs-sim call a tick (gs-bot 78 think-all; the same intents) at any bot count or bot_threads, dead ones excepted; 0, or an older gs-bot or gs-sim: each brain thinks for itself",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotThinkAll.on = new_value.to_float() >= 0.5)
	add_cvar("bot_native_think_mt", "1",
		"1: with bot_threads on, gs-sim perceives for every threaded bot at once on its own threads before the brains start (GSSimBotThinkMt, gs-bot 53; the same choices to the bit); 0: each brain perceives on its worker",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcBotThinkMt.on = new_value.to_float() >= 0.5)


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
	add_cvar("sv_native_player_pass", "1" if FcPlayerPass.enabled else "0",
		"1: the batched players' loop answers every body gate and ladder wish in one gs-sim call (same states to the bit); 0: per player in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayerPass.enabled = new_value.to_float() >= 0.5)
	add_cvar("sv_native_players_rows", "1" if FcPlayerPass.rows_fill else "0",
		"1: the players call (sv_native_players) fills every row's body gate and ladder wish in one gs-sim call before the controller batch, with no script hook per row (same states to the bit); 0: the per-row pre hook",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayerPass.rows_fill = new_value.to_float() >= 0.5)
	add_cvar("sv_native_pre_states", "1" if FcPlayerPass.states_fill else "0",
		"1: the filled players call (sv_native_players_rows) hands gs-sim each player's own state columns and takes the map volume marks from the same answer (same states to the bit); 0: script writes every row and asks the marks apart",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayerPass.states_fill = new_value.to_float() >= 0.5)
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
		"1: with sv_native_pre_states, gs-sim walks the roster at the start of the players call and script runs only for inputs with a key down or something pending (same states to the bit); 0: script walks it",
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
	add_cvar("fc_posture_native", "1" if FcPlayer.posture_native else "0",
		"1: an idle weapon tick's posture row and flinch check run in gs-sim where its library has GSSimPlayerPost (bit for bit with the script); 0: the script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.posture_native = new_value.to_float() >= 0.5)
	FcWeaponTickCvars.add_to(self)
	add_cvar("fc_mechanics_native", "1" if FcPlayer.mechanics_native else "0",
		"1: the batched tick asks gs-sim (GSSimVolumes, one call) which players are clear of every map volume and skips their pushes, ladders, water and pits (the same states as the script); 0: every player runs them",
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
	add_cvar("sv_native_unlag", str(game.native_unlag),
		"1 keeps lag-compensation history natively (GameSpice Sim GSSimUnlagRing), 0 in script",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.native_unlag = new_value.to_int()
			game.apply_native_unlag()
			log_info("native unlag changed", {"on": game.native_unlag}))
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
	add_cvar("cl_net_unsent_native", "1" if FcNetUnsent.native else "0",
		"1: gs-sim finds the players the server stopped sending in one call; 0, or an older library: a loop in script (same players)",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcNetUnsent.native = new_value.to_float() >= 0.5)

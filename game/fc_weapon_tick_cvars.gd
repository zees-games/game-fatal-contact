## The server weapon tick's switches: the native idle batch, its lean join and the census of which path each weapon takes.
## Split out of fc_module_cvars.gd for file size.

const FcPlayer := preload("fc_player.gd")
const FcPlayerRow := preload("fc_player_row.gd")
const FcRosterGuns := preload("fc_roster_guns.gd")
const FcRosterReads := preload("fc_roster_reads.gd")
const FcRosterTurn := preload("fc_roster_turn.gd")
const FcRosterWalk := preload("fc_roster_walk.gd")
const FcRustTick := preload("fc_rust_tick.gd")
const FcSpreadPass := preload("fc_spread_pass.gd")
const FcWalkAims := preload("fc_walk_aims.gd")
const FcWalkRows := preload("fc_walk_rows.gd")
const FcWalkTold := preload("fc_walk_told.gd")
const FcWalkViews := preload("fc_walk_views.gd")
const FcWeaponCensus := preload("fc_weapon_census.gd")


static func add_to(m: GSModule) -> void:
	_add_native_rows(m)
	_add_rosters(m)
	FcRustTick.add_cvar(m)
	m.add_cvar("fc_weapon_idle_batch", "1" if FcPlayer.weapon_idle_batch else "0",
		"1: every idle server weapon's native idle step runs in one gs-sim call per tick where its library has GSSimWeaponIdleBatch (bit for bit with one call each); 0: one call each",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.weapon_idle_batch = new_value.to_float() >= 0.5)
	m.add_cvar("fc_post_outcome_fast", "1" if FcPlayer.post_outcome_fast else "0",
		"1: the tick's flush posts an empty weapon outcome of an unprotected player with only its protection bookkeeping (bit for bit with the full post); 0: every outcome through the full post",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.post_outcome_fast = new_value.to_float() >= 0.5)
	m.add_cvar("fc_post_rows_lean", "1" if FcPlayer.post_rows_lean else "0",
		"1: the tick's post lane keeps its row arrays across ticks and posts idle outcomes in its loop (bit for bit); 0: rows appended and cleared each flush, each outcome posted by a call",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.post_rows_lean = new_value.to_float() >= 0.5)
	m.add_cvar("fc_walk_lean", "1" if FcPlayer.walk_lean else "0",
		"1: a settled player's turn ends on a short path and a full weapon tick refills one context per player (same states to the bit); 0: the whole finish and a new context",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.walk_lean = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_lanes", str(FcPlayer.native_lanes),
		"1: a server weapon's idle and cooling lanes come from one ask, answered by gs-sim from gs-weapon's packed lane row (the same lanes); 2: also checked against the script each tick; 0: two script asks",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(2.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.set_native_lanes(new_value.to_int()))
	m.add_cvar("sv_wide_lanes", "1" if FcPlayer.wide_lanes else "0",
		"1: the idle and cooling lanes also take a trigger's release, a trigger held through a switch and a held burst between shots (bit for bit with the full tick); 0: the full tick for those",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			var _took := FcPlayer.set_wide_lanes(new_value.to_float() >= 0.5))
	m.add_cvar("fc_weapon_cooling_row", "1" if FcPlayer.weapon_cooling_row else "0",
		"1: a server weapon whose held trigger only waits out its cadence ticks from the posture row like an idle one (bit for bit with the full tick); 0: the full weapon context every tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.weapon_cooling_row = new_value.to_float() >= 0.5)
	m.add_cvar("fc_weapon_join_lean", "1" if FcPlayer.weapon_join_lean else "0",
		"1: the idle batch's joins charge p_weapons once per flush and a server rig skips the hands call (same weapon state); 0: each join charged and asked for its hands",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.weapon_join_lean = new_value.to_float() >= 0.5)
	m.add_cvar("fc_weapon_census", "1" if FcWeaponCensus.on else "0",
		"1: count each tick which path every server weapon tick takes and why (wc_* and pwx_* in SIM_HOST_SECTIONS; a check, not for play)",
		0).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWeaponCensus.on = new_value.to_float() >= 0.5)
	# Read and written through the script so an fc-weapons below API 46 (no such flag) still loads; the cvar then does nothing.
	var rig_script: Script = AwWeaponRig
	m.add_cvar("fc_weapon_idle_lean", "0" if rig_script.get(&"idle_batch_lean") == false else "1",
		"1: a server weapon joining the native idle batch writes the rig's idle bookkeeping straight; 0: through the rig's idle helpers (same result, slower)",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			rig_script.set(&"idle_batch_lean", new_value.to_float() >= 0.5))
	# By name: an fc-weapons below API 57 has no bound; the cvar then does nothing.
	var slam_script: Script = AwWallSlam
	m.add_cvar("fc_wall_bound", "0" if slam_script.get(&"bound_first") == false else "1",
		"1: a server weapon's wall-barrel probe first asks one sphere round the eye and skips its rays and sweep in open air (the same barrel); 0: every probe each tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			slam_script.set(&"bound_first", new_value.to_float() >= 0.5))
	# By name: an fc-weapons below API 60 has no simulate_empty; the cvar then does nothing.
	m.add_cvar("fc_weapon_empty_hands", "0" if rig_script.get(&"empty_hands") == false else "1",
		"1: a server weapon tick with nothing in hand (no slot, nothing drawing or reloading) skips the weapon context, whatever is pressed (same rig state); 0: the full tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			rig_script.set(&"empty_hands", new_value.to_float() >= 0.5))


static func _add_rosters(m: GSModule) -> void:
	m.add_cvar("sv_native_walk_roster", "1" if FcRosterWalk.enabled else "0",
		"1: with sv_native_walk_told, gs-sim reads the roster for the native walk and stamps the players it answered (same states to the bit); 0: the lanes and turns are asked one by one",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcRosterWalk.enabled = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_gun_roster", "1" if FcRosterGuns.enabled else "0",
		"1: with sv_rust_tick, gs-sim reads and ends the roster's weapon turns (same turns to the bit); 0: script walks them",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcRosterGuns.enabled = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_turn_roster", "1" if FcRosterTurn.enabled else "0",
		"1: with sv_rust_tick, gs-sim finishes the moving and fighting players after their controllers (same states to the bit); 0: script finishes them",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcRosterTurn.enabled = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_roster_reads", "1" if FcRosterReads.enabled else "0",
		"1: gs-sim reads the players for the post-head rows, hull world, idle weapon posts, pickups and flag touches (same states to the bit); 0: script loops",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcRosterReads.enabled = new_value.to_float() >= 0.5)


static func _add_native_rows(m: GSModule) -> void:
	m.add_cvar("sv_native_walk_rows", "1" if FcWalkRows.enabled else "0",
		"1: gs-sim answers every player's weapon lane and quiet turn from rows written on change, and asks them again as it walks (same states to the bit); 0: each player is asked in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkRows.enabled = new_value.to_float() >= 0.5)
	m.add_cvar("fc_walk_eyes", "1" if FcPlayer.eyes_on_shot else "0",
		"1: a settled player's turn leaves its eye and shot origin as they were, as only a shot reads them and its turn writes both first (same shots); 0: written every turn",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.eyes_on_shot = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_guard", "1" if FcPlayerRow.guard_on_write else "0",
		"1: a player's spawn protection reaches gs-sim's row when it changes (gs-combat 11); 0: it is also compared once a player each tick (same states)",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayerRow.guard_on_write = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_reload", "1" if FcPlayer.native_reload else "0",
		"1: gs-sim works out what a finished reload puts in the magazine and takes from the reserve (same rounds, same ticks); 0: the weapon does it in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			var _took := FcPlayer.set_native_reload(new_value.to_float() >= 0.5))
	m.add_cvar("sv_native_use_clocks", "1" if FcPlayer.native_shots else "0",
		"1: gs-sim works out what a shot leaves in the weapon, when the next may come and the clocks after a switch (same rounds, same ticks); 0: the weapon does it in script",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			var _took := FcPlayer.set_native_shots(new_value.to_float() >= 0.5))
	m.add_cvar("sv_native_walk_spread", "1" if FcSpreadPass.due_enabled else "0",
		"1: gs-sim's walk queues and ticks the weapon spread of the settled turns it takes (same states to the bit); 0: script lists them for it",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcSpreadPass.due_enabled = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_walk_commands", "1" if FcWalkRows.commands else "0",
		"1: gs-sim says each tick whose weapon command is not the one its row holds, and only those are written (same states); 0: the lanes and turns are asked one by one",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkRows.commands = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_walk_context", "1" if FcWalkAims.enabled else "0",
		"1: gs-sim answers the aim, muzzle, speeds and posture of the quiet players whose weapon needs its whole tick (same shots to the bit); 0: script works them out",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkAims.enabled = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_walk_leave", "1" if FcWalkRows.leaves else "0",
		"1: gs-sim says what each settled turn it took still changes on the player, and only that is written (same states); 0: script writes every such turn whole",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkRows.leaves = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_walk_quiet_leave", "1" if FcWalkRows.quiet_leaves else "0",
		"1: gs-sim says the same of the quiet turns, whose weapon still ticks (same states); 0: script writes the body's half of those whole",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkRows.quiet_leaves = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_walk_turns", "1" if FcWalkRows.turns else "0",
		"1: with sv_rust_tick, the bodies of neighbouring players, moving or standing, are walked in one gs-sim call (same states); 0: one by one",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkRows.turns = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_walk_told", "1" if FcWalkTold.enabled else "0",
		"1: bots and net input tell gs-sim their weapon commands as they are made (same states); 0: script reads each player's command to ask whose moved",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkTold.enabled = new_value.to_float() >= 0.5)
	m.add_cvar("sv_native_walk_views", "1" if FcWalkViews.enabled else "0",
		"1: gs-sim keeps where the players look and hands it to the net pull, the kill view and the weapon contexts (same states); 0: script writes each player's view on his command",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcWalkViews.enabled = new_value.to_float() >= 0.5)

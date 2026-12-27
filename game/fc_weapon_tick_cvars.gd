## The server weapon tick's switches: the native idle batch, its lean join and the census of which path each weapon takes.
## Split out of fc_module_cvars.gd for file size.

const FcPlayer := preload("fc_player.gd")
const FcRustTick := preload("fc_rust_tick.gd")
const FcWeaponCensus := preload("fc_weapon_census.gd")


static func add_to(m: GSModule) -> void:
	_add_native_rows(m)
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


static func _add_native_rows(m: GSModule) -> void:
	m.add_cvar("fc_walk_eyes", "1" if FcPlayer.eyes_on_shot else "0",
		"1: a settled player's turn leaves its eye and shot origin as they were, as only a shot reads them and its turn writes both first (same shots); 0: written every turn",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcPlayer.eyes_on_shot = new_value.to_float() >= 0.5)

## Moves every tick-counted value of a running game to a new tick rate, in place, so a rate change never restarts a round: stamps keep their
## distance from now in seconds, durations their length and per-tick amounts their amount per second. The game tick counter never changes.
## Not rescaled: `_died_tick` and the unlag history, which are view tick numbers: the history is kept, so a shot in flight still finds its targets.

# Addon members are reached by name (get/set), private ones included; a name an addon does not have is skipped.

## The values that mean "never", which stay as they are.
const NEVER := -1
const LONG_AGO := -1000000


## Call after [method FcGame.set_tick_rate]. [param bot_minds] holds the bots' minds (may be null).
## [param player_tick] is the players' tick where not the game's: a networked client's game tick stays near 0 while weapons
## are stamped with the predicted tick, and rescaling about it left the client drawing no shot.
static func apply(game: Object, old: int, rate: int, bot_minds: Object = null, player_tick: int = -1) -> void:
	if game == null or old <= 0 or rate <= 0 or old == rate:
		return
	var now := int(game.call(&"current_tick"))
	var r := float(rate) / float(old)
	# Clocks kept in seconds (blinds, smoke, killview) read on: see FcGame.sim_sec.
	game.set(&"clock_shift", float(game.get(&"clock_shift")) + float(now) / float(old) - float(now) / float(rate))
	_arms(game, player_tick if player_tick >= 0 else now, r)
	_players(game, now, r, rate)
	_match(game.get(&"match_node"), now, r, rate)
	_combat(game, now, r, rate)
	_spawns(game, now, r, rate)
	_objectives(game.get(&"objectives"), now, r, rate)
	_effects(game.get(&"effects"), now, r, rate)
	_drops(game.get(&"drops"), now, r, rate)
	_map(game, now, r, rate)
	_setup(game, now, r)
	_recorders(game, now, r, rate)
	if bot_minds != null:
		var minds: Variant = bot_minds.get(&"_bot_minds")
		if minds is Dictionary:
			for mind: Object in (minds as Dictionary).values():
				# A mind gs-sim's bot table holds is rescaled here, then handed over again.
				if mind.get(&"held") != null:
					mind.call(&"take_back")
				for key: StringName in [&"throw_at", &"throw_cook_from", &"door_until", &"last_think_tick"]:
					_stamp(mind, key, now, r)
		var killview: Variant = bot_minds.get(&"killview")
		if killview is Object:
			(killview as Object).set(&"tick_rate", rate)
			_stamps((killview as Object).get(&"_held"), now, r)


static func moved(stamp: int, now: int, r: float) -> int:
	if stamp == NEVER or stamp <= LONG_AGO:
		return stamp
	return now + roundi(float(stamp - now) * r)


static func span(ticks: int, r: float) -> int:
	return maxi(1, roundi(float(ticks) * r)) if ticks > 0 else ticks


static func _stamp(o: Object, key: StringName, now: int, r: float) -> void:
	var v: Variant = o.get(key)
	if v is int:
		o.set(key, moved(v, now, r))


static func _span(o: Object, key: StringName, r: float) -> void:
	var v: Variant = o.get(key)
	if v is int:
		o.set(key, span(v, r))
	elif v is float:
		o.set(key, v * r)


static func _stamps(d: Variant, now: int, r: float) -> void:
	if d is Dictionary:
		for k: Variant in (d as Dictionary).keys():
			d[k] = moved(int(d[k]), now, r)


static func _players(game: Object, now: int, r: float, rate: int) -> void:
	for p: Object in (game.get(&"_players") as Dictionary).values():
		_health(p.get(&"health"), now, r)
		var row: Object = p.get(&"state_row")
		if row != null:
			row.call(&"push_vitals")
	for key: StringName in [&"_spawned_tick", &"_fired_tick"]:
		_stamps(game.get(key), now, r)
	var stomp: Object = game.get(&"stomp")
	if stomp != null:
		_stamps(stomp.get(&"_last_tick"), now, r)
	var horde: Object = game.get(&"horde")
	if horde != null:
		for npc: Object in (horde.get(&"_by_entity") as Dictionary).values():
			var node: Node = npc.get(&"node") if is_instance_valid(npc) else null
			var health: Node = node.get_node_or_null(^"Health") if is_instance_valid(node) else null
			if health != null:
				health.call(&"set_tick_rate", rate)
				_health(health, now, r)


## Every player's weapon clocks, on the tick the players are simulated at.
static func _arms(game: Object, now: int, r: float) -> void:
	for p: Object in (game.get(&"_players") as Dictionary).values():
		var arsenal: Object = p.get(&"arsenal")
		if arsenal != null:
			for key: StringName in [&"_buffer_until", &"_next_use_tick", &"_switch_done_tick", &"_reload_done_tick", &"_charge_started"]:
				_stamp(arsenal, key, now, r)
			_span(arsenal, &"_held_ticks", r)
		var rig: Object = p.get(&"weapons")
		if rig != null:
			for key: StringName in [&"_bash_ready_tick", &"_last_tick", &"_reload_started", &"_switch_started", &"_charge_started"]:
				_stamp(rig, key, now, r)
			for key: StringName in [&"_aim_ticks", &"_reload_ticks", &"_switch_ticks"]:
				_span(rig, key, r)


static func _health(health: Object, now: int, r: float) -> void:
	if health != null:
		_stamp(health, &"last_damage_tick", now, r)
		_stamp(health, &"invulnerable_until_tick", now, r)


static func _match(match_node: Object, now: int, r: float, rate: int) -> void:
	if match_node == null:
		return
	var config: Object = match_node.get(&"config")
	if config != null:
		config.set(&"tick_rate", rate)
	# The round timer. Negative is legal here: the round began more new-rate ticks ago than the counter holds.
	var since := int(match_node.get(&"state_since_tick"))
	match_node.set(&"state_since_tick", now + roundi(float(since - now) * r))
	var respawns: Object = match_node.get(&"respawns")
	if respawns != null:
		respawns.call(&"set_tick_rate", rate)
		_stamps(respawns.get(&"_waiting"), now, r)
	var board: Object = match_node.get(&"scoreboard")
	if board != null:
		for record: Object in (board.get(&"_records") as Dictionary).values():
			_stamp(record, &"last_active_tick", now, r)


static func _combat(game: Object, now: int, r: float, rate: int) -> void:
	for key: StringName in [&"combat", &"bullet_bridge"]:
		var o: Object = game.get(key)
		if o != null:
			o.set(&"tick_rate", rate)
			var config: Variant = o.get(&"config")
			if config is Object:
				(config as Object).set(&"tick_rate", rate)
	var knives: Object = game.get(&"knives")
	if knives != null:
		knives.set(&"tick_rate", rate)
		_span(knives, &"glide_sync_ticks", r)
		var flying: Variant = knives.get(&"_live")
		if flying is Array or flying is Dictionary:
			for k: Object in (flying if flying is Array else (flying as Dictionary).values()):
				_span(k, &"age", r)
	var projectiles: Object = game.get(&"projectiles")
	if projectiles != null:
		var done := {}
		for f: Object in projectiles.get(&"_live"):
			_span(f, &"age_ticks", r)
			var spawn: Object = f.get(&"spawn")
			if spawn != null and not done.has(spawn):
				done[spawn] = true
				_span(spawn, &"fuse_ticks", r)
				_span(spawn, &"life_ticks", r)
		projectiles.call(&"times_changed")


static func _spawns(game: Object, now: int, r: float, rate: int) -> void:
	var stack: Object = game.get(&"player_stack")
	if stack == null:
		return
	var physics: Object = stack.get(&"physics")
	if physics != null and physics.get(&"profile") != null:
		(physics.get(&"profile") as Object).set(&"tick_rate", rate)
	var roster: Object = stack.get(&"roster")
	if roster != null and roster.get(&"config") != null:
		(roster.get(&"config") as Object).set(&"tick_rate", rate)
	var teams: Object = stack.get(&"teams")
	if teams != null and teams.get(&"policy") != null:
		(teams.get(&"policy") as Object).set(&"tick_rate", rate)
	var spawns: Object = stack.get(&"spawns")
	if spawns == null:
		return
	spawns.set(&"tick_rate", rate)
	_stamps(spawns.get(&"_respawn_at"), now, r)
	_stamp(spawns, &"_next_wave_tick", now, r)
	var rules: Object = spawns.get(&"rules")
	if rules != null:
		_span(rules, &"cooldown_ticks", r)
	for site: Object in spawns.get(&"_sites"):
		if is_instance_valid(site):
			_stamp(site, &"last_used_tick", now, r)
			_span(site, &"cooldown_ticks", r)
	var protection: Object = spawns.get(&"protection")
	if protection != null:
		protection.set(&"tick_rate", rate)
		_stamps(protection.get(&"_until"), now, r)


static func _objectives(layer: Object, now: int, r: float, rate: int) -> void:
	if layer == null:
		return
	var ctf: Object = layer.get(&"ctf")
	if ctf != null:
		ctf.set(&"tick_rate", rate)
		_span(ctf, &"live_ticks", r)
	var manager: Object = layer.get(&"manager")
	if manager == null or manager.get(&"objectives") == null:
		return
	var rules: Object = manager.get(&"rules")
	if rules != null:
		for key: StringName in [&"deteriorate_ticks", &"capture_recovery_ticks", &"payload_recede_overtime_ticks"]:
			_span(rules, key, r)
	var done := {}
	for o: Object in (manager.get(&"objectives") as Object).get(&"objectives"):
		var def: Object = o.get(&"def")
		if def != null and not done.has(def):
			done[def] = true
			for key: StringName in [&"capture_ticks", &"bomb_plant_ticks", &"bomb_fuse_ticks", &"bomb_defuse_ticks",
					&"bomb_defuse_kit_ticks", &"payload_recede_ticks", &"flag_return_ticks", &"flag_pickup_delay_ticks", &"holdout_ticks"]:
				_span(def, key, r)
			var speed: Variant = def.get(&"payload_speed")
			if speed is float:
				def.set(&"payload_speed", speed / r)
		for key: StringName in [&"_remaining", &"_total", &"_actor_ticks", &"_actor_total", &"_fuse_left",
				&"return_left", &"pickup_delay_left", &"_idle_ticks"]:
			_span(o, key, r)
		_stamp_if_set(o, &"_recovery_until", now, r)
		var clocks: Variant = o.get(&"clocks")
		if clocks is Dictionary:
			for team: Variant in (clocks as Dictionary).keys():
				clocks[team] = clocks[team] * r


## A stamp whose unset value is 0.
static func _stamp_if_set(o: Object, key: StringName, now: int, r: float) -> void:
	var v: Variant = o.get(key)
	if v is int and v > 0:
		o.set(key, moved(v, now, r))


static func _effects(layer: Object, now: int, r: float, rate: int) -> void:
	var manager: Object = layer.get(&"manager") if layer != null else null
	if manager == null:
		return
	for def: Object in (manager.get(&"_defs") as Dictionary).values():
		for key: StringName in [&"duration_ticks", &"max_duration_ticks", &"tick_interval"]:
			_span(def, key, r)
	for state: Object in (manager.get(&"_states") as Dictionary).values():
		for inst: Object in state.get(&"instances"):
			for key: StringName in [&"expires_at", &"applied_at", &"next_periodic"]:
				_stamp(inst, key, now, r)
	for downed: Object in (manager.get(&"_downed") as Dictionary).values():
		_stamp(downed, &"down_at", now, r)
	_stamps(manager.get(&"_temp_at"), now, r)
	var rules: Object = manager.get(&"rules")
	if rules != null:
		rules.set(&"temp_decay_per_tick", float(rules.get(&"temp_decay_per_tick")) / r)
		rules.set(&"temp_grace_ticks", rate)


static func _drops(drops: Object, now: int, r: float, rate: int) -> void:
	if drops == null:
		return
	drops.set(&"_tick_rate", rate)
	for entry: Dictionary in (drops.get(&"_live") as Dictionary).values():
		entry["expires"] = moved(int(entry["expires"]), now, r)
	if drops.has_method(&"resync_expiry"):
		drops.call(&"resync_expiry")
	var field: Node = drops.get(&"field")
	if field == null:
		return
	field.set(&"tick_rate", rate)
	for pickup: Node in field.get_children():
		if pickup.has_method(&"set_tick_rate"):
			pickup.call(&"set_tick_rate", rate)
			_stamp(pickup, &"respawn_tick", now, r)


## The setup phase: the lock on the objectives, in game ticks, and the map's own round clocks.
static func _setup(game: Object, now: int, r: float) -> void:
	_stamp(game, &"setup_until", now, r)
	var map_io: Object = game.get(&"map_io")
	if map_io != null and map_io.get(&"rounds") != null:
		(map_io.get(&"rounds") as Object).call(&"rescale", r)
		(map_io.get(&"world") as Object).set(&"touch_interval_steps", maxi(1, int(game.get(&"tick_rate")) / 4))


## The map's jail, and its entity I/O: gs-map counts its own ticks, so its whole time axis is scaled.
static func _map(game: Object, now: int, r: float, rate: int) -> void:
	var map: Object = game.get(&"map")
	var jail: Object = map.get(&"jail") if map != null else null
	if jail != null:
		_stamp(jail, &"opened_at", now, r)
		_span(jail, &"open_ticks", r)
		_span(jail, &"cooldown_ticks", r)
	var map_io: Object = game.get(&"map_io")
	var world: Object = map_io.get(&"world") if map_io != null else null
	var io: Object = world.get(&"io") if world != null else null
	if io == null:
		return
	io.set(&"rate", rate)
	io.set(&"now", roundi(float(io.get(&"now")) * r))
	for event: Dictionary in io.get(&"_queue"):
		event["due"] = roundi(float(event["due"]) * r)
	for e: Object in io.get(&"entities"):
		if not is_instance_valid(e):
			continue
		for key: StringName in [&"_t0", &"_blocked_until", &"_pose_tick", &"ends", &"_left"]:
			var v: Variant = e.get(key)
			if v is int and v > 0:
				e.set(key, roundi(float(v) * r))
		var hurt: Variant = e.get(&"_hurt_at")
		if hurt is Dictionary:
			for k: Variant in (hurt as Dictionary).keys():
				hurt[k] = roundi(float(hurt[k]) * r)
	var use: Object = map_io.get(&"use")
	if use != null:
		var next_ok: Dictionary = use.get(&"_next_ok")
		for k: Variant in next_ok.keys():
			next_ok[k] = roundi(float(next_ok[k]) * r)


static func _recorders(game: Object, now: int, r: float, rate: int) -> void:
	var rides: Object = game.get(&"surf_rides")
	if rides != null:
		rides.set(&"tick_rate", float(rate))
		var recorder: Object = rides.get(&"recorder")
		if recorder != null:
			recorder.set(&"tick_rate", float(rate))
	var stats: Object = game.get(&"demo_stats")
	if stats != null:
		stats.set(&"tick_rate", float(rate))
		_stamps(stats.get(&"_fight_until"), now, r)

@tool
extends "fc_game_players_call.gd"

const FcNativePhases := preload("fc_native_phases.gd")
const FcTraceMirror := preload("fc_trace_mirror.gd")

## Deals an imported map's hurt volumes (`trigger_hurt`) to everybody standing in one, as
## world damage through gs-combat.
##
## [b]Real damage, where game-airdrift's is "100 or more is a death, the rest ignored"[/b],
## because a timer run has no health and this game does. The engine these maps come from
## reads the volume's `damage` as per second and deals it every half second, the first
## pulse on entering; this does the same, through [method GSCombatManager.apply_damage]
## with attacker 0, so the resolver, armour (the world type ignores it), spawn protection,
## the kill feed, the scoreboard and the statistics all hear it as they hear a fall. A
## negative amount heals, as it does there (surf_forbidden_ways_reloaded has one).
##
## On the authority only: health is the server's and replicates, so a client predicting a
## hurt would only be corrected. Its movement half (where the player is) is already
## predicted, which is all this reads.
func _hurt_from_map() -> void:
	if map == null or map.mechanics == null or map.mechanics.hurt.is_empty():
		return

	var interval := maxi(1, roundi(FcMap.FcMapMechanics.HURT_INTERVAL * float(tick_rate)))

	# Due ticks are per player AND per volume, and kept when the player steps out: the half second belongs to the volume, so a hull bobbing across a thin sheet's edge (a hop, water)
	# takes one pulse per interval rather than one per re-entry. An entry whose tick has passed means the same as none, so those go, and the table stays small.
	for key: Vector2i in _hurt_due.keys():
		if int(_hurt_due[key]) <= _tick:
			var _gone: bool = _hurt_due.erase(key)

	for id in player_ids():
		var player: FcPlayer = _players[id]
		var state := player.controller.state
		if not player.health.alive or state.mode == GSFpsState.Mode.NOCLIP:
			continue

		for i in map.mechanics.hurts_at(state.position, player.controller.tunables, state.crouch_fraction):
			var key := Vector2i(id, i)
			if _hurt_due.has(key):
				continue
			_hurt_due[key] = _tick + interval

			var amount := float(map.mechanics.hurt[i]["damage"]) * FcMap.FcMapMechanics.HURT_INTERVAL
			if amount < 0.0:
				var _healed := player.health.heal(-amount)
				continue
			if amount == 0.0 or not player.health.alive:
				continue

			var damage := GSDamage.make(0, id, amount, combat.damage_type(FcContent.DAMAGE_WORLD))
			damage.tick = _tick
			var _dealt := combat.apply_damage(damage)

## The resupply lockers (`func_regenerate`): a living player standing in one that serves their
## side is healed to full and has their ammunition refilled, once a [constant
## FcMapMechanics.REGEN_INTERVAL] while they stay. Authority only, as [method _hurt_from_map].
func _regen_from_map() -> void:
	if map == null or map.mechanics == null or map.mechanics.regen.is_empty():
		return

	var interval := maxi(1, roundi(FcMap.FcMapMechanics.REGEN_INTERVAL * float(tick_rate)))
	for id in player_ids():
		var player: FcPlayer = _players[id]
		var state := player.controller.state
		if not player.health.alive or state.mode == GSFpsState.Mode.NOCLIP:
			continue
		if int(_regen_due.get(id, 0)) > _tick:
			continue
		if not map.mechanics.regen_at(state.position, player.controller.tunables, state.crouch_fraction, team_of(id)):
			continue
		_regen_due[id] = _tick + interval
		var _healed := player.health.heal(player.health.max_health)
		player.refill_ammo(1.0)


## Everybody against the toys this tick, after they moved: a walk into a ball pushes it, then
## the box's own tick (the awake cap, the lost sent home). Authority only.
func _advance_toys(delta: float) -> void:
	if toys == null or toys.count() == 0:
		return
	for id in player_ids():
		var player: FcPlayer = _players[id]
		if not player.health.alive:
			continue
		var state := player.controller.state
		var tunables := player.controller.tunables
		var radius := tunables.radius if tunables != null else 0.35
		var height := lerpf(tunables.stand_height, tunables.crouch_height, state.crouch_fraction) if tunables != null else FcPlayer.stand_height()
		var _pushed := toys.push_from(state.position, state.velocity, radius, height)
	toys.advance(delta)

## Every shot this tick against the toys: the first toy along each pellet, nearer than any wall, is pushed by gs-props' `shot`. The
## shot goes on as if the toy were not there, so a ball is never cover. Authority only.
func _shoot_toys(shots: Array[GSShot]) -> void:
	# shot_along arrived at gs-props level 6; an older checkout has no such method.
	if toys == null or toys.count() == 0 or shots.is_empty() or GSAddonApi.build_level("gs_props") < 6:
		return
	var layout: GSPhysicsLayout = player_stack.physics.layout if player_stack != null and player_stack.physics != null else null
	var level := layout.layer_mask(&"world") if layout != null else 1
	for shot in shots:
		var directions: Array = shot.pellets if not shot.pellets.is_empty() else [shot.direction]
		# Each pellet carries the shot's damage, as gs-combat resolves them.
		for raw: Variant in directions:
			var _pushed := toys.shot_along(shot.origin, raw as Vector3, maxf(shot.max_range, 1.0), shot.damage, level)

## Starts gs-sim's hull world for this players' loop (cvar `fc_hull_native`): where everybody stands, their hull
## sizes, who is alive, and which movers may gather natively (not lag-compensated: [method _solid_hulls_for]'s
## `remote` false). Their movement bodies then gather in the motor tick with no script call, the answer
## [method _add_hulls_local]'s. With [member FcHullGrid.verify] the world is filed but the bodies gather by script,
## and each gather is checked against it. Null when off or without the library.
func _begin_hull_world() -> Object:
	if not (FcHullGrid.native and FcHullGrid.fast) or not GSFpsPhysicsBody.native_hull_world_available():
		return null
	if _hull_world == null:
		_hull_world = ClassDB.instantiate(&"GSSimHullWorld")
	var n := _roster.size()
	_hull_world_data.resize(n * 6)
	var lagged := remote_feet_fn.is_valid()
	var lags_known := FcHullGrid.enabled and remote_lags_fn.is_valid()
	var bind := not FcHullGrid.verify
	for i in range(n):
		var p := _roster[i]
		var o := i * 6
		var flags := 0
		if p != null and p.controller != null and p.controller.state != null:
			var feet := p.controller.state.position
			var tunables := p.controller.tunables
			_hull_world_data[o] = feet.x
			_hull_world_data[o + 1] = feet.y
			_hull_world_data[o + 2] = feet.z
			_hull_world_data[o + 3] = tunables.radius
			_hull_world_data[o + 4] = tunables.stand_height
			flags = 1 | (2 if p.health.alive else 0)
			var native := bind and (not lagged or (lags_known and not bool(remote_lags_fn.call(_roster_ids[i]))))
			if p.use_hull_world(_hull_world, i, native) and native:
				flags |= 4
		elif p != null:
			var _off := p.use_hull_world(null, -1, false)
		_hull_world_data[o + 5] = flags
	_hull_world.begin(_roster_ids, _hull_world_data, body_rules.pair_fn, HULL_REACH_SQ)
	return _hull_world


## Makes the motor batch once and notes whether its gs-player-controller has post_row.
func _create_motor_batch() -> void:
	_motor_batch = GSFpsMotorBatch.new()
	_motor_post_row = _motor_batch.has_method(&"post_row")


func _start_motor_batch(delta: float) -> bool:
	if _motor_batch == null:
		_create_motor_batch()
	var was_on := _native_tick_on
	_native_tick_on = _native_tick.start(_motor_batch, _tick_events)
	if _native_tick_on != was_on:
		# The posture rows go to whichever gs-sim object runs them this tick (the same answer either way).
		_post_native = _native_tick.native if _native_tick_on else null
	return _motor_batch.start(delta)


## The players' loop, one whole tick after another.
func _tick_players(commands: Dictionary, delta: float, use_grid: bool, hull_world: Object, shots: Array[GSShot]) -> void:
	if shot_debug:
		_debug_commands = commands
	# Once a tick, not per player: the level check stats the addon's folder on disk (~90 us a player a tick at 64 players).
	var knife_charge := knives != null and GSAddonApi.build_level("gs_weapon") >= 41
	# `FcFrameProbe.fine` (bench `--fine 1`) splits this loop's own work from the player's tick.
	var fine := FcFrameProbe.fine
	var t_fine := 0
	for id in player_ids():
		var player: FcPlayer = _players[id]

		if not player.health.alive:
			continue

		if fine:
			t_fine = Time.get_ticks_usec()
		var pair: Array = commands.get(id, [])
		_pre_vy[id] = player.controller.state.velocity.y
		FcWeaponDropWiring.input(self, id, player, pair)
		var move: GSFpsCommand = pair[0] if pair.size() > 0 else GSFpsCommand.new()
		var fire: GSWeaponCommand = pair[1] if pair.size() > 1 else GSWeaponCommand.new()
		if knives != null:
			knives.input(id, player, fire)
			player.windup = knives.call(&"charge_of", id) if knife_charge else -1.0

		if move != null and fire != null:
			_note_activity(id, player.score_key if player.player_id == id else str(id))
			if surf_rides != null:
				surf_rides.before(id, player)
			if fine:
				FcFrameProbe.add(&"pl_pre", t_fine)
				t_fine = Time.get_ticks_usec()
			var outcome := player.simulate_tick(_tick, delta, move, fire)
			if fine:
				FcFrameProbe.add(&"pl_sim", t_fine)
				t_fine = Time.get_ticks_usec()
			if surf_rides != null:
				surf_rides.after(id, player, move, _tick)
			if use_grid:
				_hull_grid.moved(id, player)
			if hull_world != null:
				var feet := player.controller.state.position
				hull_world.moved(player.hull_slot, feet.x, feet.y, feet.z)
				hull_world.set_alive(player.hull_slot, player.health.alive)
			if demo_stats != null:
				demo_stats.after(id, player, move, fire, _tick)
			shots.append_array(outcome.shots)
			if shot_debug:
				_debug_fire(id, player, outcome)
			_note_protected_action(id, player, move, not outcome.shots.is_empty())

			# Before the horde ticks, so the monsters hear it this tick.
			if horde != null and (not outcome.shots.is_empty() or not outcome.spawns.is_empty()):
				horde.note_fire(id, player.controller.state.position)
			# A rocket is launched and flown, not resolved as a shot (FcProjectiles).
			if projectiles != null:
				projectiles.accept(outcome)
			if fine:
				FcFrameProbe.add(&"pl_post", t_fine)


## [method _tick_players] with the motors in gs-sim's batch: first every player's part before its motor in roster order,
## then again in order each motor tick (a run of them is one native call, each seeing the earlier ones moved) and the rest
## of that player's tick. A player whose tick ends elsewhere than its motor left it (a pit, a death) has the later rows
## run again, so the states are the one-by-one loop's as long as no turn changes another player ([member FcHullGrid.batch_faults]).
## The batched loop's first pass with the players' pre-motor pass in one gs-sim call (FcPlayerPass): every ticking
## player's row gathered, the gate and ladder wish answered for the roster, then each controller begun as the script pass does.
func _tick_players_pass1_native(ids: Array, commands: Dictionary, delta: float, knife_charge: bool, surfing: bool, fine: bool) -> void:  # perf-lint: allow untyped_array the roster and its command pairs arrive untyped from the net layer, as in _tick_players_batched
	var n := ids.size()
	var rows := _player_pass.rows
	if _pass_index.size() < n:
		_pass_index.resize(n)
	var k := 0
	var t_fine := 0
	for i in range(n):
		var id: int = ids[i]
		var player: FcPlayer = _players[id]
		_batch_rows[i] = -1
		if not player.health.alive:
			continue
		if fine:
			t_fine = Time.get_ticks_usec()
		_pre_vy[id] = player.controller.state.velocity.y
		var pair := _batched_input(id, player, commands.get(id, _NO_PAIR), knife_charge, surfing, t_fine)
		if pair.is_empty():
			continue
		_batch_pairs[i] = pair
		if fine:
			FcFrameProbe.add(&"pl_pre", t_fine)
		player.pre_row(_tick, delta, pair[0], rows, k * FcPlayerPass.IN)
		_pass_index[k] = i
		k += 1
	if k == 0:
		return
	_player_pass.run(k)
	var out := _player_pass.out
	for j in range(k):
		var i: int = _pass_index[j]
		var player: FcPlayer = _players[ids[i]]
		var controller := player.controller
		var t_ctl := Time.get_ticks_usec()
		var d := player.pre_apply(_tick, out, j * FcPlayerPass.OUT)
		if fine:
			_batch_rows[i] = _fine_add(player, controller, d, t_ctl)
		else:
			_batch_rows[i] = _motor_batch.add(controller.motor, controller.state, controller.current_command, d) if d > 0.0 and controller.begin_tick(_tick, d) else -2
		player.ctl_usec = Time.get_ticks_usec() - t_ctl


func _tick_players_batched(commands: Dictionary, delta: float, hull_world: Object, shots: Array[GSShot]) -> void:
	if shot_debug:
		_debug_commands = commands
	# Once a tick, not per player: the level check stats the addon's folder on disk (~90 us a player a tick at 64 players).
	var knife_charge := knives != null and GSAddonApi.build_level("gs_weapon") >= 41
	var fine := FcFrameProbe.fine
	var t_fine := 0
	var t_tb := FcFrameProbe.lap_start()
	var ids := player_ids()
	var n := ids.size()
	# The surf rides follow the map once a tick, not once per player (~4 us a player a tick of lookups that change nothing).
	var lean := FcPlayer.lean_tick
	var surfing := lean and surf_rides != null and surf_rides.begin_tick()
	# Off a surf map the rides' after() only answers is_on() false (~3 us a player a tick of a dispatch that does nothing).
	_surf_after = surf_rides != null and (surfing or not lean)
	if _batch_rows.size() < n:
		_batch_rows.resize(n)
		_batch_pairs.resize(n)
	_activity.begin(match_node)
	_head_due = _native_tick_on and FcPostHeadPass.enabled and _head_pass.ready_on(_native_tick.native)
	_head_ids = ids
	var rows: GSFpsTickEvents = _tick_events if FcHullGrid.events else null
	if rows != null and FcNativeTick.players and _players_call_ready():
		t_tb = FcFrameProbe.lap(&"tb_setup", t_tb)
		for i in range(n):
			_batch_pairs[i] = commands.get(ids[i], _NO_PAIR)
		_tick_players_call(delta, hull_world, shots, ids, knife_charge, surfing, rows, fine)
		t_tb = FcFrameProbe.lap(&"tb_players", t_tb)
		_flush_posts(shots)
		t_tb = FcFrameProbe.lap(&"tb_flush", t_tb)
		_dispatch_tick_events(rows, ids, t_tb)
		_close_batch_counts(fine)
		return
	_player_pass.begin(n)
	if _player_pass.active:
		_tick_players_pass1_native(ids, commands, delta, knife_charge, surfing, fine)
	t_tb = FcFrameProbe.lap(&"tb_setup", t_tb)
	for i in range(n if not _player_pass.active else 0):
		var id: int = ids[i]
		var player: FcPlayer = _players[id]
		_batch_rows[i] = -1
		if not player.health.alive:
			continue
		if fine:
			t_fine = Time.get_ticks_usec()
		var pair: Array = commands.get(id, [])
		_pre_vy[id] = player.controller.state.velocity.y
		pair = _batched_input(id, player, pair, knife_charge, surfing, t_fine)
		if pair.is_empty():
			continue
		_batch_pairs[i] = pair
		var move: GSFpsCommand = pair[0]
		if fine:
			FcFrameProbe.add(&"pl_pre", t_fine)
			t_fine = Time.get_ticks_usec()
		player.tick_pre(_tick, move)
		var controller := player.controller
		var t_ctl := Time.get_ticks_usec()
		# -2: the controller does not tick (not started, or a far bot's body sitting this tick out); the rest of the player's tick still runs.
		var d := player.body_delta(_tick, delta, controller.current_command)
		if fine:
			_batch_rows[i] = _fine_add(player, controller, d, t_ctl)
		else:
			_batch_rows[i] = _motor_batch.add(controller.motor, controller.state, controller.current_command, d) if d > 0.0 and controller.begin_tick(_tick, d) else -2
		player.ctl_usec = Time.get_ticks_usec() - t_ctl
		if fine:
			FcFrameProbe.add(&"pl_sim", t_fine)
	t_tb = FcFrameProbe.lap(&"tb_pass1", t_tb)
	# Every row that is not -1 went through the activity note (dead, or a null command, is -1).
	_activity.note(ids, _batch_rows, _tick, _activity_stride_now() if _activity.active else 1)
	t_tb = FcFrameProbe.lap(&"tb_note", t_tb)
	if FcPlayer.mechanics_native:
		_volume_pre.mark(_tick, ids, _players, _batch_rows)
	t_tb = FcFrameProbe.lap(&"tb_mark", t_tb)
	_batched_pass2(ids, n, rows, delta, hull_world, shots, fine)
	t_tb = FcFrameProbe.lap(&"tb_pass2", t_tb)
	_flush_posts(shots)
	t_tb = FcFrameProbe.lap(&"tb_flush", t_tb)
	_dispatch_tick_events(rows, ids, t_tb)
	_close_batch_counts(fine)


## The batched loop's second pass: each prepared player's motor row finished in roster order, with its edges written to
## [param rows] (null: the controller emits them itself).
func _batched_pass2(ids: Array[int], n: int, rows: GSFpsTickEvents, delta: float, hull_world: Object, shots: Array[GSShot], fine: bool) -> void:
	# The idle players' posture rows in one gs-sim call (flushed before anything that could see their weapon ticks):
	# the controller state is read in GDScript once per player instead of per field.
	var post_lane := FcPlayer.posture_native and GSSim.has(&"players")
	if post_lane and _post_native == null:
		_post_native = FcPlayer.make_native_post()
	var post_from: GSFpsMotorBatch = _motor_batch if post_lane and _motor_post_row else null
	_demo_gated = FcHullGrid.demo_flush_gate and demo_stats != null
	for i in range(n):
		var row := _batch_rows[i]
		if row == -1:
			continue
		var id: int = ids[i]
		var player: FcPlayer = _players[id]
		if not player.health.alive:
			# Killed by an earlier player's turn after its own tick was prepared.
			FcHullGrid.batch_faults += 1
			if row >= 0:
				_motor_batch.skip(row)
			continue
		var controller := player.controller
		controller.event_rows = rows
		controller.event_entity = i
		_finish_batched_player(i, row, id, player, delta, hull_world, shots, fine, post_lane, post_from)
		controller.event_rows = null


## The batched loop's motor edges: every row derived in one call (gs-sim's `GSSimTickEvents`, or the script), then each row's
## events and the signals its end_tick held (surface, modifiers, simulated; gs-player-controller 54, `fc_tick_rows.gd`)
## dispatched to its controller in roster order.
## [param ids] is the loop's roster; a row's entity is its index. Null [param events] (`fc_tick_events 0`): the controllers
## emitted their own edges.
func _dispatch_tick_events(events: GSFpsTickEvents, ids: Array[int], t_tb: int) -> void:
	if events == null or events.row_count == 0:
		return
	var count := events.derive()
	var by_row := FcNativeTick.rows_dispatch()
	if by_row != null:
		var _done: Variant = by_row.dispatch(events, ids, _players)
	else:
		# Below level 54 the controllers emitted their own surface, modifier and simulated signals: only the events.
		var ints := events.ints
		var cursor := 0
		while cursor < count:
			var player: FcPlayer = _players.get(ids[ints[cursor * GSFpsTickEvents.INTS]])
			if player == null:
				cursor += 1
				continue
			cursor = player.controller.dispatch_events(events, cursor)
	events.clear()
	FcFrameProbe.lap(&"tb_events", t_tb)


## The motor batch's tick counters into the probe (fine only) and the hull grid's totals, then zeroed.
func _close_batch_counts(fine: bool) -> void:
	if fine:
		FcFrameProbe.count(&"cn_runs", _motor_batch.runs)
		FcFrameProbe.count(&"cn_retakes", _motor_batch.retakes)
		FcFrameProbe.count(&"cn_stale", _motor_batch.stale)
		FcFrameProbe.count(&"cn_rows", _motor_batch.rows)
		_motor_batch.runs = 0
		_motor_batch.retakes = 0
	FcHullGrid.batch_faults += _motor_batch.stale
	FcHullGrid.batch_rows += _motor_batch.rows
	_motor_batch.stale = 0
	_motor_batch.rows = 0


## The first half of the controller's batched tick with [code]c_*[/code] laps (fine probe only): body gap, begin, motor row.
func _fine_add(player: FcPlayer, controller: GSFpsController, d: float, t_ctl: int) -> int:
	var t := FcFrameProbe.lap(&"c_delta", t_ctl)
	if d <= 0.0:
		return -2
	if not controller.begin_tick(_tick, d):
		FcFrameProbe.lap(&"c_begin", t)
		return -2
	t = FcFrameProbe.lap(&"c_begin", t)
	var row := _motor_batch.add(controller.motor, controller.state, controller.current_command, d)
	FcFrameProbe.lap(&"c_add", t)
	return row


## Advances the whole game one tick. The order is the point: players simulate and produce shots; the shots are resolved against the world as it is after everyone has moved;
## the match's clock and win check run last, so a kill scored on this tick can end the round on this tick. [param commands] is `{player id: [GSFpsCommand, GSWeaponCommand]}`;
## a player with no entry repeats their last command, as a dropped input packet should look.
func tick(commands: Dictionary = {}) -> void:
	_tick += 1
	_sync_round_freeze()

	var shots: Array[GSShot] = []
	var delta := 1.0 / float(tick_rate)

	_pre_vy.clear()
	var t_sim := Time.get_ticks_usec()
	var t_tp := FcFrameProbe.lap_start()
	_ensure_roster()
	# sv_trace_mirror (replicated): native motors collide against the map's mirror on the server and the predicting
	# client alike, the space is the fallback.
	FcTraceMirror.bind_players(self, _roster)
	var use_grid := FcHullGrid.enabled and body_rules.solid and _roster.size() >= FcHullGrid.min_players
	var hull_world: Object = null
	if use_grid:
		hull_world = _begin_hull_world()
		t_tp = FcFrameProbe.lap(&"tp_hullw", t_tp)
		if FcHullGrid.can_file(hull_world):
			_hull_grid.begin_native(hull_world, _roster, _roster_ids)
		else:
			_hull_grid.begin(_roster, _roster_ids)
		t_tp = FcFrameProbe.lap(&"tp_grid", t_tp)
	if is_authority:
		# Once a tick, not once per player in the drop wiring's input: the trace is built later than the drop layer.
		FcWeaponDropWiring.hook_shots(self)
	if hull_world != null and FcHullGrid.batch and not GSFpsMotor.profile and _start_motor_batch(delta):
		t_tp = FcFrameProbe.lap(&"tp_start", t_tp)
		_tick_players_batched(commands, delta, hull_world, shots)
		if _native_tick_on:
			_native_tick.step(_roster, _roster_ids, hull_world, delta)
		FcNativePhases.tally(FcNativePhases.MOTOR, true)
	else:
		t_tp = FcFrameProbe.lap(&"tp_start", t_tp)
		_tick_players(commands, delta, use_grid, hull_world, shots)
		if not _roster.is_empty():
			FcNativePhases.tally(FcNativePhases.MOTOR, GSFpsPhysicsBody.native_enabled)
	t_tp = FcFrameProbe.lap(&"tp_loop", t_tp)

	_hull_grid.live = false
	if hull_world != null:
		hull_world.end()
	FcFrameProbe.lap(&"tp_end", t_tp)
	FcFrameProbe.add(&"tick_players", t_sim)

	# The toys after everybody moved: a walk into a ball sends it on. Then every shot that
	# passes one pushes it, before the combat resolves the shot, which a toy never stops.
	if is_authority:
		_advance_toys(delta)
		_shoot_toys(shots)

	var t_shots := Time.get_ticks_usec()
	var t_lap := FcFrameProbe.lap_start()
	if is_authority:
		_unlag_record()
		t_lap = FcFrameProbe.lap(&"s_unlag", t_lap)
		for shot in shots:
			_resolve_tick_shot(shot, commands)
		t_lap = FcFrameProbe.lap(&"s_resolve", t_lap)
		if bullet_bridge != null:
			bullet_bridge.tick(float(_tick))
			FcFrameProbe.lap(&"s_bullets", t_lap)
	FcFrameProbe.add(&"tick_shots", t_shots)

	_tick_world_systems(shots, delta, t_lap)


## One shot of this tick, traced where its shooter saw the others: the command carries how far behind the
## client was drawing (-1 for a local player or bot: nothing is rewound).
func _resolve_tick_shot(shot: GSShot, commands: Dictionary) -> void:  # perf-lint: allow all once per shot resolve (not per entity per tick); _log_shot_debug runs only under sv_shot_debug
	_fired_tick[shot.attacker] = _tick
	var pair: Array = commands.get(shot.attacker, [])  # perf-lint: allow all once per shot resolve (not per entity per tick); _log_shot_debug runs only under sv_shot_debug
	var lag: float = float(pair[2]) if pair.size() > 2 else -1.0
	# The tick the client measured that lag from: a command applied late (or a late tap) is still traced at the
	# frame the shooter drew, never one tick on per tick of delay (fc-native-jumpy-hitreg-1).
	var base: int = int(pair[3]) if pair.size() > 3 and int(pair[3]) >= 0 else _tick
	_unlag_shooter = shot.attacker
	_unlag_shot = true
	# Every human shot, a view lag or not: one the client sent with none is traced unrewound, and was the tap
	# missing from these lines.
	if shot_debug and pair.size() > 2:
		_unlag_ray = shot
		_unlag_nearest = {}  # perf-lint: allow all once per shot resolve (not per entity per tick); _log_shot_debug runs only under sv_shot_debug
		_unlag_skipped = {}  # perf-lint: allow all once per shot resolve (not per entity per tick); _log_shot_debug runs only under sv_shot_debug
	_resolving_shot = shot
	_unlag_fired_tick = mini(base, _tick)
	_resolve_shot(shot, float(mini(base, _tick)) - lag if lag >= 0.0 else -1.0)
	# Before the shot stops being the one resolving: the bridge names the tap a HIT was from by it.
	if not _unlag_traded.is_empty():
		_confirm_traded_hits(shot)
	_unlag_fired_tick = -1
	_resolving_shot = null
	_unlag_shot = false
	if _unlag_ray != null:
		_log_shot_debug(shot, lag)


## [member shot_debug]'s line for one human hitscan shot, after it was traced and the targets put back.
func _log_shot_debug(shot: GSShot, lag: float) -> void:
	var victims: Array = []  # perf-lint: allow all once per shot resolve (not per entity per tick); _log_shot_debug runs only under sv_shot_debug
	var landed: Array = []  # perf-lint: allow all once per shot resolve (not per entity per tick); _log_shot_debug runs only under sv_shot_debug
	for damage in shot.damages:
		victims.append(damage.victim)
		# What the hit did: health and armour taken, or why it was refused (a protected spawn, a dead body).
		landed.append(damage.refusal if damage.refusal != "" else str(snappedf(damage.health_lost + damage.armour_absorbed, 0.1)))  # perf-lint: allow all once per shot resolve (not per entity per tick); _log_shot_debug runs only under sv_shot_debug
	GSLog.warn(CHANNEL, "shot debug", {"by": shot.attacker, "tick": _tick, "view": snappedf(float(_tick) - lag, 0.001) if lag >= 0.0 else -1.0,  # perf-lint: allow all once per shot resolve (not per entity per tick); _log_shot_debug runs only under sv_shot_debug
		"origin": shot.origin.snappedf(0.001), "dir": shot.direction.snappedf(0.00001), "hit": victims, "landed": landed,
		"impacts": shot.impacts.slice(0, 3), "nearest": _unlag_nearest, "skipped": _unlag_skipped})
	_unlag_ray = null


func _tick_world_systems(shots: Array[GSShot], delta: float, t_lap: int) -> void:
	var t_world := Time.get_ticks_usec()
	t_lap = FcFrameProbe.lap_start()
	if map_io != null:
		map_io.tick()
		t_lap = FcFrameProbe.lap(&"w_map_io", t_lap)

	# After the shots, before everything that can end the round: a hurt volume that kills
	if is_authority:
		_resolve_stomps()
		t_lap = FcFrameProbe.lap(&"w_stomps", t_lap)

	# somebody is a death the win check below has to count this tick.
	if is_authority:
		_hurt_from_map()
		_regen_from_map()
		t_lap = FcFrameProbe.lap(&"w_hurt", t_lap)

	# After the shots, before the match: a kill from a rocket or a monster must be counted
	# before the win check, or the round is decided a tick late.
	if projectiles != null:
		projectiles.tick(delta)
		t_lap = FcFrameProbe.lap(&"w_projectiles", t_lap)

	if grenades != null:
		grenades.tick(delta)
		t_lap = FcFrameProbe.lap(&"w_grenades", t_lap)

	if knives != null and is_authority:
		knives.tick(_tick, delta)
		t_lap = FcFrameProbe.lap(&"w_knives", t_lap)

	_tick_scene_systems(delta, t_lap, t_world)


func _tick_scene_systems(delta: float, t_lap: int, t_world: int) -> void:
	if props != null:
		props.tick(delta)
		t_lap = FcFrameProbe.lap(&"w_props", t_lap)

	if horde != null:
		horde.tick(delta)
		t_lap = FcFrameProbe.lap(&"w_horde", t_lap)

	if effects != null:
		effects.tick(delta)
		t_lap = FcFrameProbe.lap(&"w_effects", t_lap)

	if objectives != null:
		objectives.tick(delta)
		t_lap = FcFrameProbe.lap(&"w_objectives", t_lap)

	if spectate != null:
		spectate.tick(delta)
		FcFrameProbe.lap(&"w_spectate", t_lap)

	FcFrameProbe.add(&"tick_world", t_world)

	# Expires spawn protection, so a player whose protection ran out is killable this tick.
	var t_stack := Time.get_ticks_usec()
	if player_stack != null:
		player_stack.tick(_tick)
	FcFrameProbe.add(&"tick_stack", t_stack)

	# After everybody moved: a point is taken where its taker ended the tick.
	var t_drops := Time.get_ticks_usec()
	if drops != null and is_authority:
		t_lap = FcFrameProbe.lap_start()
		var sweepers := _drop_sweepers()
		t_lap = FcFrameProbe.lap(&"d_sweepers", t_lap)
		drops.tick(_tick, sweepers)
		FcFrameProbe.lap(&"d_tick", t_lap)
	FcFrameProbe.add(&"tick_drops", t_drops)

	_sweep_jail_button()

	var t_rest := Time.get_ticks_usec()
	_tick_rest(delta)
	FcFrameProbe.add(&"tick_rest", t_rest)

## Loadouts come from a store, which may be slow. A respawn may not be.
##
## The player is already in the world with whatever they had; the loadout arrives a
## frame or two later. Awaiting it inside the respawn handler would make every spawn
## wait on a disk or a network round trip.
func _apply_loadout_deferred(id: int) -> void:
	var player := player_for(id)

	if player == null:
		return

	if player.arsenal.slots().is_empty():
		# The class's loadout first: `GSPlayerClassDef.loadout_id` is the field a mode changes to change what
		# everybody spawns holding, and it reached nothing until this line. The hardcoded pair below is the
		# fallback for a game with no catalogue, which is what `give_default_loadout` always was.
		var from_class := (
			player_stack != null and player_stack.give_class_loadout(player)
		)

		if from_class:
			player.hold(FcContent.DEFAULT_SLOT)
		else:
			player.give_default_loadout()

	apply_loadout(id, true)

func _on_respawn_due(key: String, spawn: GSSpawnPoint, tick: int) -> void:
	var id := int(key)
	var player := player_for(id)

	if player == null:
		return

	# [b]The director chooses; gs-match's point is the fallback.[/b] Both read the same
	# markers — `FcPlayerStack.refresh_spawns` copies gs-match's own `GSSpawnPoint`s
	# into the director — so this is not a second set of spawns, it is a better choice
	# among one set: enemy distance, line of sight, occupancy and a per-site cooldown,
	# none of which gs-match models.
	#
	# It is also where spawn protection is granted, which is the half that has to go
	# through here. `GSSpawnProtection.grant` is called inside `choose` and nowhere
	# else, so a game that took gs-match's point and skipped this has an empty ledger
	# and a `protection.advance()` that does nothing — which is what this one had.
	var at := Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0))

	if spawn != null:
		at = spawn.spawn_transform()

	# Fine laps (`--sim_sections 2`): a round start respawns everybody in one tick.
	var t_lap := FcFrameProbe.lap_start()
	if player_stack != null:
		var chosen := player_stack.choose_spawn(id)

		if chosen.ok:
			at = (chosen.value as GSSpawnChoice).transform
		elif spawn == null:
			# No point from either. Worth a line: the fallback below is the origin, and
			# a player standing at (0, 1, 0) on every respawn is a map with no usable
			# spawns rather than a player who found a strange corner.
			GSLog.warn(CHANNEL, "nothing chose a spawn", {
				"key": key, "why": chosen.error.message
			})

	t_lap = FcFrameProbe.lap(&"sp_choose", t_lap)
	player.hitboxes.enabled = true
	player.spawn(at, tick, match_node.spawn_protection_ticks())
	t_lap = FcFrameProbe.lap(&"sp_spawn", t_lap)
	_spawned_tick[id] = _tick
	_protect_anchor.erase(id)
	_fired_tick.erase(id)
	if _round_frozen_ids.has(id):
		_release_from_round(id, player)
	# Everybody else already holds the last sync's answer: a round start respawning 32 walked all 32 per respawn.
	var want := round_frozen()
	if want != _round_frozen_want:
		_sync_round_freeze()
	elif want and player.is_alive():
		_freeze_for_round(id, player)
	t_lap = FcFrameProbe.lap(&"sp_freeze", t_lap)

	# [b]`FcEffects.on_spawn` was written, documented, and called by nothing.[/b] It
	# clears what survived the last life, stands the player up, and applies `PROTECTED` —
	# so until this line Fatal Contact's own spawn-protection effect had never been applied
	# to anybody, and a player who died burning respawned still burning. The family's
	# "a value produced correctly and consumed by nothing", for the third time in this
	# one respawn path.
	if effects != null:
		effects.on_spawn(id)
	t_lap = FcFrameProbe.lap(&"sp_effects", t_lap)

	_apply_loadout_deferred(id)
	t_lap = FcFrameProbe.lap(&"sp_loadout", t_lap)

	player_spawned.emit(player)
	FcFrameProbe.lap(&"sp_signal", t_lap)

func _on_match_state_changed(from: GSMatch.State, to: GSMatch.State) -> void:
	# A new round has its own first blood, and nobody's revenge carries over from warmup.
	if to == GSMatch.State.LIVE:
		medals.reset_round()
		# And every toy home: a ball parked in a doorway during warmup is not a round's
		# head start for anybody.
		if toys != null and is_authority:
			toys.reset()
	match_state_changed.emit(from, to)

func _build_match() -> GSResult:
	# DUPLICATED, not used directly. A Resource is a reference in GDScript, so handing
	# gs-match the catalogue's own rules would mean a server that raised a score limit
	# at runtime had edited the mode every later match reads.
	var rules: GSMatchRules = mode.rules.duplicate()

	# The exports override the mode when they are set, so a server can keep the mode
	# and change the numbers. Zero means "whatever the mode said".
	_override_rules(rules)

	match_node = GSMatch.new()
	match_node.name = "Match"
	match_node.rules = rules
	match_node.register_service = false

	# Built here rather than left to gs-match, which would otherwise make an untagged
	# `GSTeam.standard_pair()`. The tags are the whole point — see `FcMode.teams`.
	# A map that tags no sides is cut into two halves that start apart before its spawn points are made (a map change
	# comes through here as well as the first setup), so every map can host a team mode.
	if mode.is_team_mode() and team_spawn_split:
		var _split := map.split_spawns_for_teams()

	if mode.is_team_mode():
		var manager := GSTeamManager.new()
		manager.name = "Teams"
		manager.teams = mode.teams()
		match_node.teams = manager
		match_node.add_child(manager)

	var config := GSMatchConfig.new()
	config.tick_rate = tick_rate
	config.auto_start = false
	config.balance_between_rounds = false
	match_node.config = config

	# **Collect spawn points from THIS game and nowhere else.**  `GSMatch.setup` calls
	# `refresh_spawns`, which with no `spawns_ref` walks `get_tree().current_scene` — the whole
	# tree.
	var mine := GSNodeRef.new()
	mine.mode = GSNodeRef.Mode.PARENT
	match_node.spawns_ref = mine

	add_child(match_node)

	# Spawn points come from the map, not from the scene: a headless server never
	# instantiates the level's nodes, and a match with no spawn points is a match
	# nobody ever appears in.
	for index in range(map.spawns.size()):
		var point := GSSpawnPoint.new()
		point.name = "Spawn%02d" % match_node.spawn_points().size()
		point.transform = map.spawns[index]
		point.cooldown_ticks = int(2.0 * float(tick_rate))

		# The map's tag, which is what a team's `spawn_tag` matches against. An
		# untagged point stays available to everybody.
		var tag := map.spawn_tag(index)

		if tag != &"":
			point.tags.append(tag)

		add_child(point)
		match_node.add_spawn_point(point)
		_spawn_points.append(point)

	# Where everyone is, so the spawn selector can put a player away from the fight.
	# Without this it falls back to cooldowns alone and will happily spawn someone in
	# front of the player who just killed them.
	match_node.position_fn = func(key: String) -> Vector3:
		var player := player_for(int(key))
		return player.controller.state.position if player != null else Vector3.ZERO

	match_node.respawn_due.connect(_on_respawn_due)
	match_node.state_changed.connect(_on_match_state_changed)

	return GSResult.success(null)

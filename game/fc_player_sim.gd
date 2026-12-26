@tool
## The player's simulation: one tick's movement, hit zones, the batched passes' rows and the weapons' tick, on top of
## the body's presentation ([code]fc_player_body.gd[/code]).
extends "fc_player_body.gd"

const FcNativeVitals := preload("fc_native_vitals.gd")
const FcWalkAims := preload("fc_walk_aims.gd")
const FcGrenadeCook := preload("fc_grenade_cook.gd")


## Squeezes the hit zones down with the body: a crouched player is drawn about a quarter lower, and an unscaled head zone
## floated above the crouched head, so a shot at the drawn head landed on the chest. Heights (and capsule lengths) scale,
## widths do not, and the feet stay on the ground.
func fit_hitboxes_to_stance() -> void:
	if controller != null:
		fit_hitboxes_to_crouch(controller.state.crouch_fraction)

## Where a drawn shot meets this player, for fc-weapons' spark ray (AwShotFx.body_trace, fc-weapons API 51, through FcClient.shot_body_trace): the server's
## hit zones, never the movement capsule (0.305 m against a 0.229 m torso), so a spark on the body means the server's
## shot can hit it. Empty when the ray passes between the zones or there are no zones to ask.
func shot_fx_trace(from: Vector3, dir: Vector3, reach: float) -> Dictionary:  # perf-lint: allow all once per fired shot; fc-weapons arsenal is an untyped addon object probed with has_method for pin skew
	if hitboxes == null or not hitboxes.enabled:
		return {}  # perf-lint: allow all once per fired shot; fc-weapons arsenal is an untyped addon object probed with has_method for pin skew
	# A drawn remote body is never ticked here, so its zones stayed standing while the body crouched: the spark (and the
	# hit marker) landed above a crouched head the server's fitted zones miss (hosted hitreg, 1 tap in 20).
	fit_hitboxes_to_stance()
	var hit := hitboxes.intersect_ray(from, dir.normalized(), reach)
	if not hit.ok():
		return {}  # perf-lint: allow all once per fired shot; fc-weapons arsenal is an untyped addon object probed with has_method for pin skew
	return {"position": hit.point, "normal": hit.normal}  # perf-lint: allow all once per fired shot; fc-weapons arsenal is an untyped addon object probed with has_method for pin skew

## The zones fitted to [param crouch] (0 standing, 1 crouched): the present stance, or the one a rewound shot was drawn at.
func fit_hitboxes_to_crouch(crouch: float) -> void:
	if hitboxes == null or controller == null:
		return
	# The tunables read once (a named get on the controller), not for the test and again for the use.
	var t := controller.tunables
	if t == null:
		return
	_fit_hitboxes_k(lerpf(1.0, FcPlayerTunables.crouch_zone_ratio(t.stand_height, t.crouch_height), clampf(crouch, 0.0, 1.0)))

## The zones at height scale [param k] ([method fit_hitboxes_to_crouch]'s, or gs-sim's post-head row's).
func _fit_hitboxes_k(k: float) -> void:
	if FcHullGrid.enabled and k == _fit_k:
		return
	_fit_k = k
	for box in hitboxes.hitboxes():
		if not box.has_meta(&"stand_y"):
			box.set_meta(&"stand_y", box.position.y)
			box.set_meta(&"stand_h", box.height)
		var y: float = box.get_meta(&"stand_y")
		var h: float = box.get_meta(&"stand_h")
		box.position.y = y * k
		if box.shape == GSHitbox.Shape.CAPSULE:
			box.height = maxf(h * k, box.radius * 2.0 + 0.02)


## Sideways speed across the aim (positive right) that bends the wall-shot barrel; zero while wall-running, as the drawn view does.
static func wall_shot_strafe(state: GSFpsState) -> float:
	if state.is_wall_running():
		return 0.0
	return state.velocity.dot(Basis(Vector3.UP, deg_to_rad(state.yaw)).x)


## Whether the rig has simulate_idle (fc-weapons API 24); the live shell pins 21, whose idle tick is simulate_tick with no context.
static var idle_tick := GSAddonApi.build_level("fc_weapons") >= 24

## Whether an idle tick hands the rig its posture as a row (fc-weapons API 33, simulate_idle_row): one native call per
## idle weapon instead of the arsenal asking idle_still and idle_posture. Bit-exact either way; off is the A/B arm.
static var idle_row_lane := GSAddonApi.build_level("fc_weapons") >= 33


## Advances the player one tick. [b]The order is not arbitrary.[/b] Movement runs first so the shot leaves from where the
## player ends the tick: half a tick of movement at Fatal Contact speeds is fifteen centimetres, which at range is a miss.
func simulate_tick(
	tick: int,
	delta: float,
	movement_command: GSFpsCommand,
	combat_command: GSWeaponCommand
) -> GSWeaponOutcome:
	if not health.alive:
		return GSWeaponOutcome.nothing("Dead.")
	if chute_worn: chute.update(controller.motor, controller.state, movement_command)
	tick_pre(tick, movement_command)
	var t_ctl := Time.get_ticks_usec()
	var d := body_delta(tick, delta, movement_command)
	if d > 0.0:
		controller.simulate_tick(tick, d)
	FcFrameProbe.add(&"p_controller", t_ctl)
	return tick_post(tick, delta, combat_command)


## Body tiers (gs-bot 23, on above bot_tier_body_above players): ticks between this bot's motor ticks, written by [code]FcBots[/code]
## from [method GSBotThinkTier.body_period] for a bot no person sees, nears or fights; 1 = every tick (people, and
## every bot while [code]bot_tier_body_every_near/far[/code] are 1 or the match has no more than [code]bot_tier_body_above[/code] players).
var body_every: int = 1
## The tick of this player's last motor tick, for [method body_delta].
var body_last_tick: int = -1
## Ticks this body sat out, for the bench.
static var body_skipped := 0
## A gap longer than this (a death, a map change) is not made up.
const BODY_MAX_GAP := 8
## [method body_delta] reads the state's packed columns (gs-player-controller 36: previous buttons 13, mode 9, slide 17,
## wall run 22, yaw 12) instead of six property calls per bot per tick; false is the property path (cvar ctl_native).
static var body_cols := GSAddonApi.build_level("gs_player_controller") >= 36
## What [method body_delta] answered last, for the batched loop's [method GSFpsController.end_tick].
var body_d := 0.0


## The motor's delta this tick: [param delta] at full rate; 0.0 when the body sits out under [member body_every] (view and tick
## count still advance); else the ticks since its last motor tick times [param delta]. Any edge ticks at once: a button change,
## a waiting push, or anything but walking on the ground (air, slide, wall run, ladder, swim).
func body_delta(tick: int, delta: float, command: GSFpsCommand) -> float:
	var gap := tick - body_last_tick
	if body_last_tick < 0 or gap <= 0 or gap > BODY_MAX_GAP:
		body_last_tick = tick
		body_d = delta
		return delta
	var s := controller.state
	if body_cols:
		# The state's columns ([code]GSFpsStateColumns[/code], gs-player-controller 36), fetched by name so older builds parse.
		var f: PackedFloat64Array = s.get(&"_f")
		if gap >= body_every or command.buttons != int(f[13]) or controller.has_external_velocity() \
				or int(f[9]) != GSFpsState.Mode.GROUND or f[17] >= 0.0 or f[22] >= 0.0:
			body_last_tick = tick
			body_d = delta * float(gap)
			return body_d
		f[12] = command.yaw
	elif gap >= body_every or command.buttons != s.previous_buttons or controller.has_external_velocity() \
			or not s.is_grounded() or s.is_sliding() or s.is_wall_running():
		body_last_tick = tick
		body_d = delta * float(gap)
		return body_d
	else:
		s.yaw = command.yaw
	s.pitch = command.pitch
	s.tick += 1
	body_skipped += 1
	body_d = 0.0
	return 0.0


## Where this tick started ([method tick_pre]) and what its controller cost before the motor (the batched loop's).
var _tick_start := Vector3.ZERO
var ctl_usec := 0


## [method simulate_tick] up to the controller's tick; the game's batched loop runs the controller's two halves itself.
func tick_pre(tick: int, movement_command: GSFpsCommand) -> void:
	var fine := FcFrameProbe.fine
	var t_fine := Time.get_ticks_usec() if fine else 0
	# Where the tick starts, for the pushes: "was this player in a booster last tick" is
	# asked of this position rather than remembered. See `fc_map_mechanics.gd`.
	# The state read once (a named get on the controller) for the start, the yaw and the view below.
	var s := controller.state
	_tick_start = s.position
	_yaw_before_tick = s.yaw
	# The previous state's position before this tick replaces it: two ticks back after it.
	# previous_position() (gs-player-controller 25) is render_state(0.0).position without duplicating the state, once per player per tick.
	_position_two_back = controller.previous_position()
	ladder.now = tick
	var view := GSFpsMotor._view_basis(s.yaw, 0.0)
	var intent: Vector3 = view.right * movement_command.move.x + view.forward * movement_command.move.y
	ladder.wish = Vector3(intent.x, 0.0, intent.z).normalized()
	_hull_tick = tick
	FcSolidBody.apply_movement(controller, movement_command, solid_hulls_fn, player_id, _hull_tick)
	if fine:
		FcFrameProbe.add(&"p_pre", t_fine)


## [method tick_pre] and the inputs of [method body_delta] as one row of the batched loop's native pass
## (FcPlayerPass, gs-sim's [code]GSSimServerTick.pre[/code]): [param row] at [param at] gets the pass's 13 floats; the
## ladder wish and the gate's answer come back through [method pre_apply]. Only with [member body_cols].
func pre_row(tick: int, delta: float, movement_command: GSFpsCommand, row: PackedFloat64Array, at: int) -> void:
	var fine := FcFrameProbe.fine
	var t_fine := Time.get_ticks_usec() if fine else 0
	var s := controller.state
	_tick_start = s.position
	_yaw_before_tick = s.yaw
	_position_two_back = controller.previous_position()
	ladder.now = tick
	# The wish is the unsanitised move's, as in tick_pre.
	row[at + 10] = _yaw_before_tick
	row[at + 11] = movement_command.move.x
	row[at + 12] = movement_command.move.y
	_hull_tick = tick
	FcSolidBody.apply_movement(controller, movement_command, solid_hulls_fn, player_id, _hull_tick)
	if fine:
		FcFrameProbe.add(&"p_pre", t_fine)
	var f: PackedFloat64Array = s._f  # gs-player-controller 36 columns; the floor (39) has them
	row[at] = tick
	row[at + 1] = body_last_tick
	row[at + 2] = body_every
	row[at + 3] = delta
	row[at + 4] = controller.current_command.buttons
	row[at + 5] = f[13]
	row[at + 6] = 1.0 if controller.has_external_velocity() else 0.0
	row[at + 7] = f[9]
	row[at + 8] = f[17]
	row[at + 9] = f[22]


## [method pre_row] for the pass that reads the state's columns itself (FcPlayerPass.run_states): the same saves, then
## [param row] at [param at] gets only the 6 floats the columns do not hold.
func pre_head(tick: int, movement_command: GSFpsCommand, row: PackedFloat64Array, at: int) -> void:
	var fine := FcFrameProbe.fine
	var t_fine := Time.get_ticks_usec() if fine else 0
	var s := controller.state
	_tick_start = s.position
	_yaw_before_tick = s.yaw
	_position_two_back = controller.previous_position()
	ladder.now = tick
	# The wish is the unsanitised move's, as in tick_pre.
	row[at + 4] = movement_command.move.x
	row[at + 5] = movement_command.move.y
	_hull_tick = tick
	FcSolidBody.apply_movement(controller, movement_command, solid_hulls_fn, player_id, _hull_tick)
	row[at] = body_last_tick
	row[at + 1] = body_every
	row[at + 2] = controller.current_command.buttons
	row[at + 3] = 1.0 if controller.has_external_velocity() else 0.0
	if fine:
		FcFrameProbe.add(&"p_pre", t_fine)


## The native pass's answer for this player ([param out] at [param at]: kind, delta, wish x, wish z), applied as
## [method tick_pre]'s wish and [method body_delta]'s bookkeeping; returns the delta [method body_delta] would have.
func pre_apply(tick: int, out: PackedFloat64Array, at: int) -> float:
	ladder.wish = Vector3(out[at + 2], 0.0, out[at + 3])
	var kind := int(out[at])
	if kind != 2:
		body_last_tick = tick
		body_d = out[at + 1]
		return body_d
	var command := controller.current_command
	var s := controller.state
	var f: PackedFloat64Array = s._f  # gs-player-controller 36 columns; the floor (39) has them
	f[12] = command.yaw
	s.pitch = command.pitch
	s.tick += 1
	body_skipped += 1
	body_d = 0.0
	return 0.0


## [method simulate_tick] after the controller's tick: the map's mechanics, the health and the weapons.
func tick_post(tick: int, delta: float, combat_command: GSWeaponCommand) -> GSWeaponOutcome:
	if tick_post_head(tick, delta, combat_command):
		var still := _idle_row()
		return tick_idle_row(_posture_row, still)
	return tick_weapons(tick)


## [method tick_post] up to its weapons. True when they tick idle through the row lane: the caller then hands
## [method tick_idle_row] the posture row (FcGame's batched loop fills every such player's in one gs-sim call).
func tick_post_head(tick: int, delta: float, combat_command: GSWeaponCommand) -> bool:
	_post_head(tick, delta)
	return _post_tail(tick, delta, combat_command)


# hot-script: the hitboxes and the map's volumes (script hooks; may move, hurt or kill). GSSimRosterTurn.take_headed calls it by name.
func _post_head(tick: int, delta: float) -> void:
	if not _post_head_fast(tick):
		var fine := FcFrameProbe.fine
		var t_fine := Time.get_ticks_usec() if fine else 0
		_post_moved = false
		fit_hitboxes_to_stance()
		if fine:
			FcFrameProbe.add(&"p_hitbox", t_fine)
		var t_mech := Time.get_ticks_usec()
		if _volumes_asked_tick != tick and mechanics_native and volume_pre != null:
			# Its own lap inside p_mechanics (never in p_hitbox), so a recording names the per-player volume ask.
			var t_mark := Time.get_ticks_usec() if fine else 0
			volume_pre.mark_one(tick, self)
			if fine:
				FcFrameProbe.lap(&"pm_mark", t_mark)
		var clear := _volumes_skip(tick, _tick_start)
		_run_map_mechanics(_tick_start, delta, clear)
		var t_follow := Time.get_ticks_usec() if fine else 0
		_follow_map_volumes(clear)
		if fine:
			FcFrameProbe.lap(&"pm_follow", t_follow)
		FcFrameProbe.add(&"p_mechanics", t_mech)


# native-twin: GSSimRosterTurn.take_headed (the command, health, muzzle and weapon lanes, from where the volumes left it)
func _post_tail(tick: int, delta: float, combat_command: GSWeaponCommand) -> bool:
	# Fine clocks (perf_bench --weapon-us) split ph_tail into its command copy, health, muzzle and weapon-lane asks.
	# Read once: outside a recording the laps below are skipped here, not called to return 0 (a static call each).
	var fine_tail := FcFrameProbe.fine
	var t_tail := Time.get_ticks_usec() if fine_tail else 0
	var t_part := Time.get_ticks_usec() if fine_tail else 0

	var state := controller.state

	# The aim comes from the movement command, not from a second sample (a shot would leave at another angle than the
	# view's). Copied into this player's own command, which nothing keeps past the tick: no new object per player a tick.
	_command.slot = combat_command.slot
	_command.buttons = combat_command.buttons
	_command.yaw = state.yaw
	_command.pitch = state.pitch
	_view_owed = false
	if not is_nan(late_fire_aim.x):
		_command.yaw = late_fire_aim.x
		_command.pitch = late_fire_aim.y
		late_fire_aim = Vector2(NAN, 0.0)
	_late_behind_now = late_fire_behind
	late_fire_behind = 0
	if not rust_turn:
		_settle_turn(tick)
	if flag_one_hand:  # the untyped static call's own first test, here typed: 31 calls a tick for a flag one carries
		FcFlagCarry.filter_command(self, _command)
	if chute_worn:
		FcParachuteMode.filter_command(self, _command)
	FcGrenadeCook.filter_command(self, _command, tick)
	aiming = _command.is_pressed(BUTTON_AIM)
	_flashlight_hands(_command.is_pressed(FcFlashlight.BUTTON), delta)
	if fine_tail:
		FcFrameProbe.add(&"pt_command", t_part)
		t_part = Time.get_ticks_usec()

	if FcNativeVitals.enabled and state_row.owns_regen:
		if tick >= state_row.regen_at:
			state_row.step_regen(tick, delta)
	else:
		health.tick(tick, delta)
	if fine_tail:
		FcFrameProbe.add(&"pt_health", t_part)
		t_part = Time.get_ticks_usec()

	# Read once: it walks the view's global transform, and the combat origin and the weapon context want the same point.
	_muzzle = muzzle_position()
	if _combat != null:
		_combat.set_authoritative_origin(player_id, _muzzle)
	if fine_tail:
		FcFrameProbe.add(&"pt_muzzle", t_part)
		t_part = Time.get_ticks_usec()

	# The posture feeds the spread (running, air, slide and crouch change the cone): the arsenal asks
	# [method _idle_posture] for the same fields the context below gets, so a moving player takes this path too.
	_posture_tick = tick
	if not rust_turn:
		_take_lane(tick)
	if fine_tail:
		FcFrameProbe.add(&"pt_lanes", t_part)
		FcFrameProbe.lap(&"ph_tail", t_tail)
	return (_idle_now or _cool_now) and idle_row_lane and controller != null


## Which weapon lane this tick takes, into [member _idle_now] and [member _cool_now]: one ask of the rig's
## [code]lane_for[/code] ([member native_lanes]), or would_idle, then would_cool.
func _ask_lanes(tick: int) -> void:
	if native_lanes != 0 and lanes_ask:
		var cool_ok := weapon_cooling_row and cooling_lane and controller != null
		var lane: int = weapons.call(&"lane_for", _command, tick, cool_ok and controller.state.sprinting,  # perf-lint: allow dynamic_call fc-weapons below 74 has no lane_for; gated by lanes_ask
			cool_ok and not controller.tunables.sprint_can_shoot, cool_ok)
		_idle_now = lane == 1
		_cool_now = lane == 2
	else:
		_idle_now = weapons.would_idle(_command)
		_cool_now = not _idle_now and _would_cool(tick)


## For the parity suite: an answered lane also asks the script; [member lane_misses] counts the ones that disagree and
## the script's answer stands. Off in play. [member lane_told]: player ticks gs-sim answered, counted with it on.
static var lane_verify := false
static var lane_told: int = 0
static var lane_misses: int = 0


## This tick's weapon lane: [code]FcLanePass[/code]'s answer while it holds, else [method _ask_lanes].
func _take_lane(tick: int) -> void:
	var told := state_row.lane_for(tick, _command)
	if told < 0:
		_ask_lanes(tick)
		return
	_idle_now = told == FcPlayerRow.LANE_IDLE
	# gs-sim's row does not know the sprint: a carrier who sprints and may not shoot takes the full tick.
	_cool_now = told == FcPlayerRow.LANE_COOL and controller != null \
		and not (controller.state.sprinting and not controller.tunables.sprint_can_shoot)
	# would_idle (sv_native_lanes 0) knows no due tick, so a waiting reload or switch is not compared.
	if lane_verify and not (weapons.arsenal.is_reloading() or weapons.arsenal.is_switching()):
		lane_told += 1
		var idle := _idle_now
		var cool := _cool_now
		_ask_lanes(tick)
		if idle != _idle_now or cool != _cool_now:
			lane_misses += 1


## gs-sim's post-head row for this player ([code]fc_post_head_pass.gd[/code]): the tick it was answered on and its
## index in [member _head_out]; the tunables revision the cached reach test and crouch ratio were made at.
var _head_tick := -1
var _head_row := 0
var _head_rev := -1
var _head_reach := false
var _head_ratio := 1.0
## The tick [code]FcSettledPass[/code] found this player's turn settled on, quiet up to its weapon on, and where in its answer.
var _settled_tick := -1
var _quiet_tick := -1
var _settled_at := 0
## Where [code]FcWalkAims.out[/code] answers this player, on which tick and for which pitch.
var _aim_at := 0
var _aim_tick := -1
var _aim_pitch := 0.0
## The answer the row indexes ([code]FcPostHeadPass[/code] hands every row's player the one array).
var _head_out := PackedFloat64Array()
## For the parity suite: an answered row also runs the script's tests, [member head_misses] counts the rows that
## disagree and the player takes the script path. Off in play. [member head_fast]: players that took the fast path.
static var head_verify := false
static var head_fast: int = 0
static var head_checked: int = 0
static var head_misses: int = 0
## Cvar fc_post_head_script_rows: 1 lets a row gs-sim did not answer (its motor slot did not run: the body sat the tick
## out) take the same fast head from the script's own skip test and scale; 0 sends it down the script's whole head. [member head_script]: player ticks that did.
static var head_script_rows := true
static var head_script: int = 0
## Floats per answered row (gs_sim_players::post_head OUT).
const HEAD_OUT := 6


## The post-head pass's gate for this player on [param tick]: 1 marked clear with a body inside the prefilter's
## reaches ([method _volumes_skip]'s tests but the distance), 0 not, -1 no row (no motor or tunables).
func head_gate(tick: int) -> float:
	var ctl := controller
	if ctl == null:
		return -1.0
	# The motor and the tunables read once each (named gets on the controller), per player per tick in the head pass.
	var motor := ctl.motor
	var t := ctl.tunables
	if motor == null or t == null:
		return -1.0
	var mt := motor.tunables
	var rev := mt.revision * 65536 + t.revision if mt != null else -1
	if rev < 0:
		return -1.0
	if rev != _head_rev:
		_head_rev = rev
		var slack := FcVolumePrefilter.SLACK
		var side := mt.radius + ladder.reach + slack
		var up := maxf(mt.stand_height, swim.waist) + slack
		_head_reach = side <= minf(minf(FcVolumePrefilter.BELOW.x, FcVolumePrefilter.BELOW.z), minf(FcVolumePrefilter.ABOVE.x, FcVolumePrefilter.ABOVE.z)) \
			and up <= FcVolumePrefilter.BELOW.y and slack <= FcVolumePrefilter.ABOVE.y
		_head_ratio = FcPlayerTunables.crouch_zone_ratio(t.stand_height, t.crouch_height)
	return 1.0 if _head_reach and _volumes_clear_tick == tick else 0.0


## [method tick_post_head]'s head from gs-sim's row: a player marked clear whose feet stayed within the slack of the
## tick start and still stand where the motor left them fits its zones at the row's scale, skips the map's volumes
## (counted as [method _volumes_skip]'s skip) and keeps only the fall-out check. False runs the script's head.
func _post_head_fast(tick: int) -> bool:
	if _head_tick != tick:
		return false
	_head_tick = -1
	var out := _head_out
	var b := _head_row * HEAD_OUT
	if b + HEAD_OUT > out.size():
		return false
	var state := controller.state
	var skip := false
	var k := 1.0
	if out[b] == 1.0:
		var end := Vector3(out[b + 3], out[b + 4], out[b + 5])
		if end != state.position or _volumes_clear_tick != tick:
			return false
		skip = out[b + 1] == 1.0
		k = out[b + 2]
	elif head_script_rows and _volumes_clear_tick == tick:
		# No slot ran for the row (a far bot's body sat this tick out, body_delta): the script's own skip test and scale.
		skip = _volumes_skip(tick, _tick_start)
		if not skip:
			return false
		k = lerpf(1.0, _head_ratio, clampf(state.crouch_fraction, 0.0, 1.0))
		head_script += 1
	else:
		return false
	if head_verify or mechanics_verify:
		var t := controller.tunables
		head_checked += 1
		if skip != _volumes_skip(tick, _tick_start) \
				or k != lerpf(1.0, FcPlayerTunables.crouch_zone_ratio(t.stand_height, t.crouch_height), clampf(state.crouch_fraction, 0.0, 1.0)):
			head_misses += 1
		return false
	if not skip or _tick_start.distance_squared_to(state.position) > FcVolumePrefilter.SLACK * FcVolumePrefilter.SLACK:
		return false
	_post_moved = false
	if hitboxes != null:
		_fit_hitboxes_k(k)
	if _map != null and _map.mechanics != null:
		if _map.mechanics.acts() or not ladder.volumes.is_empty() or not swim.volumes.is_empty():
			_post_moved = true
		mechanics_skips += 1
		if not lean_tick or global_position != state.position:
			global_position = state.position
	if _map != null and _map.is_imported():
		var feet := state.position
		if feet.y < _map.bounds.position.y - _fall_out_depth and not _map.spawns.is_empty():
			var at: Transform3D = _map.spawns[0]
			controller.teleport(at.origin, rad_to_deg(at.basis.get_euler().y), 0.0)
			_post_moved = true
			_forget_drawn()
	head_fast += 1
	return true


## [method tick_post_head] for a turn [code]FcSettledPass[/code] found settled or quiet: its writes, in its order, without
## its asks; the caller sets the weapon lane. [param k]: the hitbox height scale. [param settled]: no weapon tick follows it.
func quiet_turn(tick: int, delta: float, combat_command: GSWeaponCommand, k: float, settled: bool = false) -> void:
	var state := controller.state
	_post_moved = false
	if hitboxes != null:
		_fit_hitboxes_k(k)
	if _map.mechanics != null:
		mechanics_skips += 1
		if not lean_tick or global_position != state.position:
			global_position = state.position
	head_fast += 1
	_command.slot = combat_command.slot
	_command.buttons = combat_command.buttons
	_command.yaw = state.yaw
	_command.pitch = state.pitch
	_view_owed = false
	_late_behind_now = 0
	aiming = _command.is_pressed(BUTTON_AIM)
	if tick >= state_row.regen_at:
		state_row.step_regen(tick, delta)
	if not (settled and eyes_on_shot):
		_muzzle = FcWalkAims.out[_aim_at + 1] if _aim_holds(tick, state) else muzzle_position()
		if _combat != null:
			_combat.set_authoritative_origin(player_id, _muzzle)
	_posture_tick = tick


## `GSSimPlayerState.leave_walk`'s flags.
const LEFT_FRESH := 1
const LEFT_MOVED := 2
const LEFT_COMMAND := 4
const LEFT_SPRINT := 8
const LEFT_COOL := 16
const LEFT_QUIET := 32
const LEFT_VIEW := 64


## Writes the view gs-sim kept for the last settled turn ([constant LEFT_VIEW]) on [member _command], for a script that reads it.
func take_view() -> void:
	_view_owed = false
	var row := state_row
	var held := PackedFloat64Array()
	if row._table != null and row.slot >= 0:
		held = row._table.aim_view(row.slot)
	var kept := held.size() == 2
	_command.yaw = held[0] if kept else controller.state.yaw
	_command.pitch = held[1] if kept else controller.state.pitch


## [method quiet_turn] and [code]FcSettledPass.leave[/code] for a settled turn after another: only what [param word] says changed
## is written. Hitbox scale is compared, as a spawn may have rebuilt them. A quiet one ([constant LEFT_QUIET]) leaves its muzzle
## too, as its weapon only idles or cools, unless gs-sim takes the weapon turn ([member rust_turn]): that may shoot.
func settled_again(tick: int, delta: float, fire: GSWeaponCommand, k: float, word: int) -> void:
	var state := controller.state
	var row := state_row
	_settled_tick = -1
	_post_moved = false
	if hitboxes != null and (k != _fit_k or not FcHullGrid.enabled):
		_fit_hitboxes_k(k)
	if (word & LEFT_MOVED) != 0 and _map.mechanics != null:
		global_position = state.position
	if (word & LEFT_COMMAND) != 0 or rust_turn:
		_command.slot = fire.slot
		_command.buttons = fire.buttons
		aiming = _command.is_pressed(BUTTON_AIM)
	_view_owed = (word & LEFT_VIEW) != 0
	if not _view_owed:
		_command.yaw = state.yaw
		_command.pitch = state.pitch
	if tick >= row.regen_at:
		row.step_regen(tick, delta)
	_posture_tick = tick
	_cool_now = (word & LEFT_COOL) != 0
	_idle_now = not _cool_now
	if (word & LEFT_QUIET) != 0:
		_quiet_tick = -1
		if not rust_turn:
			_note_switch(tick)
			return
		_idle_now = false
		_cool_now = false
		_late_behind_now = 0
		_muzzle = muzzle_position()
		if _combat != null:
			_combat.set_authoritative_origin(player_id, _muzzle)
		return
	protected_view = false
	weapons._last_tick = tick
	row._idle_rev = row.hands_rev
	row._idle_tick = tick


## Settles the weapon a client's firing command says it fired with ([member fire_weapon]) in hand before the weapon tick judges the shot, when this
## server's copy of the switch runs behind the client's: a slot request carried on a lost or repeated command started the switch a tick or more later
## here, and the shot the client drew was refused as "Switching." (or fired the holstered gun) while the client counted a hit.
func _settle_fired_weapon(index: int, tick: int) -> void:
	if arsenal == null or not _command.is_pressed(GSWeaponCommand.BUTTON_ATTACK) or not arsenal.has_method(&"settle_in_hand"):  # perf-lint: allow all once per fired shot; fc-weapons arsenal is an untyped addon object probed with has_method for pin skew
		return
	var id := FcContent.weapon_at(index)
	var current := arsenal.current_def()
	if id == &"" or (current != null and current.id == id and not arsenal.is_switching()):
		return
	if not arsenal.is_switching() or _switch_seen_tick < 0:
		return
	for s: int in arsenal.slots():
		var slot := arsenal.slot_at(s)
		if slot == null or slot.def == null or slot.def.id != id:
			continue
		if s != arsenal.current_slot() and _command.slot != s:
			return
		if tick - _switch_seen_tick + fire_settle_slack_ticks < _switch_owed(s, slot.def):
			return
		if arsenal.call(&"settle_in_hand", s):  # perf-lint: allow all once per fired shot; fc-weapons arsenal is an untyped addon object probed with has_method for pin skew
			fire_settled += 1
		return


## The ticks a switch to [param slot] ([param def]) takes from where this server first saw it: the deploy, plus the holster
## of the weapon it left when that was still in hand then (the hand still holds it now, or [member _switch_seen_from] was it).
func _switch_owed(slot: int, def: GSWeaponDef) -> int:
	var owed := arsenal.ticks_for(def, def.deploy_ticks)
	var from := arsenal.current_slot() if arsenal.current_slot() != slot else _switch_seen_from
	if from == slot or from < 0:
		return owed
	var left := arsenal.slot_at(from)
	return owed + (arsenal.ticks_for(left.def, left.def.holster_ticks) if left != null and left.def != null else 0)


## Notes the tick this server's switch was first seen under way, and the slot then in hand, for [method _settle_fired_weapon].
func _note_switch(tick: int) -> void:
	if arsenal == null or not arsenal.is_switching():
		_switch_seen_tick = -1
		_switch_seen_from = -1
	elif _switch_seen_tick < 0:
		_switch_seen_tick = tick
		_switch_seen_from = arsenal.current_slot()


## The idle (or cooling, [method _would_cool]) weapon tick of a [method tick_post_head] that answered true: [param row]
## is [method _idle_row]'s (its first 9 floats), [param still] its still flag.
func tick_idle_row(row: PackedFloat64Array, still: bool) -> GSWeaponOutcome:
	var t_wp := Time.get_ticks_usec()
	var out: GSWeaponOutcome = weapons.call(&"simulate_cooling_row", _command, _posture_tick, row) if _cool_now \
		else weapons.simulate_idle_row(_command, _posture_tick, row, still)
	_idle_hands()
	FcFrameProbe.add(&"p_weapons", t_wp)
	if FcWeaponCensus.on:
		FcFrameProbe.add(&"pwx_cool_row" if _cool_now else &"pwx_idle_row", t_wp)
	if FcFrameProbe.fine:
		FcFrameProbe.charge_weapon_phases()
	return out


## What a weapon turn starts with: the switch it may have seen, and the weapon the client fired.
func _settle_turn(tick: int) -> void:
	_note_switch(tick)
	if fire_weapon > 0:
		_settle_fired_weapon(fire_weapon, tick)
		fire_weapon = 0


## The whole script turn for a player whose turn was left to GSSimWorld ([member rust_turn]), which handed it back.
func owed_turn(tick: int) -> GSWeaponOutcome:
	_idle_now = false
	_cool_now = false
	empty_lane = false
	_settle_turn(tick)
	return tick_weapons(tick)


## The weapon tick of a [method tick_post_head] that answered false.
func tick_weapons(tick: int) -> GSWeaponOutcome:
	var t_wp := Time.get_ticks_usec()
	var out: GSWeaponOutcome
	# A shooter with nothing pressed and nothing under way ticks the weapon in hand and no more: the rig
	# builds its own posture then, so the context below (a dozen writes and an extra dictionary) is skipped.
	if _idle_now:
		if _view_owed and not idle_tick:
			take_view()
		out = weapons.simulate_idle(_command, tick) if idle_tick else weapons.simulate_tick(_command, tick, null)
		_idle_hands()
		FcFrameProbe.add(&"p_weapons", t_wp)
		if FcWeaponCensus.on:
			FcFrameProbe.add(&"pwx_idle_ctx", t_wp)
		if FcFrameProbe.fine:
			FcFrameProbe.charge_weapon_phases()
		return out
	# Nothing in hand (no slot, nothing drawing or reloading): whatever is pressed, no tick reads a context (fc-weapons 60).
	if empty_lane:
		out = weapons.call(&"simulate_empty", _command, tick)  # perf-lint: allow dynamic_call fc-weapons below API 60 has no simulate_empty; gated by empty_lane
		if out != null:
			_late_behind_now = 0
			FcFrameProbe.add(&"p_weapons", t_wp)
			if FcWeaponCensus.on:
				FcFrameProbe.add(&"pwx_empty", t_wp)
			return out
	var ctx := _weapon_context(tick, _muzzle, controller.state)
	if FcFrameProbe.fine:
		FcFrameProbe.add(&"p_wctx", t_wp)
		t_wp = Time.get_ticks_usec()

	# Through the rig, which runs the arsenal and then the bash. It keeps the previous
	# command itself, for the edge triggers the arsenal was once handed it for.
	out = weapons.simulate_tick(_command, tick, ctx)
	# A late shot is timed from its own command's tick, as the shooter's client timed it (gs-weapon 62).
	if _late_behind_now > 0:
		if out != null and out.used and arsenal != null and arsenal.has_method(&"rebase_next_use"):  # perf-lint: allow all once per fired shot; fc-weapons arsenal is an untyped addon object probed with has_method for pin skew
			arsenal.call(&"rebase_next_use", -_late_behind_now)  # perf-lint: allow all once per fired shot; fc-weapons arsenal is an untyped addon object probed with has_method for pin skew
		_late_behind_now = 0
	FcFrameProbe.add(&"p_weapons", t_wp)
	if FcWeaponCensus.on:
		FcFrameProbe.add(&"pwx_full", t_wp)
	if FcFrameProbe.fine:
		FcFrameProbe.charge_weapon_phases()
	return out


# The rig's idle tick asks the shared player bridge for the sprint, and this player has none of
# its controller nodes: without this the hands never go to the sprint carry on a plain run.
func _idle_hands() -> void:
	var hands := weapons.view_model()
	if hands != null:
		hands.set_sprinting(controller.state.sprinting)

## Whether gs-sim's answer for this player is the one script would work out: same columns, same view.
func _aim_holds(tick: int, state: GSFpsState) -> bool:
	return _aim_tick == tick and not state.batch_dirty and _command.pitch == _aim_pitch and _command.yaw == state.yaw \
			and FcWalkAims.hold()


## The weapon context of a tick that does more than idle.
func _weapon_context(tick: int, muzzle: Vector3, state: GSFpsState) -> GSWeaponContext:
	# Pushed in from the simulated state, never read out of a rendered one: an
	# interpolated position differs between client and server by design, and feeding it to the spread makes the spread differ too.
	if _view_owed:
		take_view()
	var ctx: GSWeaponContext
	if walk_lean:
		ctx = _refilled_context()
		ctx.entity = player_id
		ctx.tick = tick
		ctx.origin = muzzle
	else:
		ctx = GSWeaponContext.make(player_id, tick, muzzle, _command.aim_direction())
	if walk_lean and _aim_holds(tick, state):
		_aim_context(ctx)
	else:
		if walk_lean:
			ctx.direction = _command.aim_direction().normalized()
		ctx.speed = state.horizontal_speed()
		ctx.airborne = not state.is_grounded()
		ctx.crouched = state.is_crouched()
		ctx.sliding = state.is_sliding()
		ctx.wall_running = state.is_wall_running()
		# Sideways speed across the aim, positive right: the client's gun tilts with it, so the wall shot must too.
		ctx.extra[&"strafe"] = wall_shot_strafe(state)
	ctx.sprinting = state.sprinting
	ctx.hurt_tick = health.last_damage_tick if health.last_damage_tick >= 0 else -1
	ctx.sprint_blocks_fire = not controller.tunables.sprint_can_shoot
	ctx.sprint_shot_follows_barrel = controller.tunables.sprint_shot_follows_barrel
	ctx.authority = arsenal.authority
	return ctx


## [method _weapon_context]'s reads of the body, from gs-sim's answer.
func _aim_context(ctx: GSWeaponContext) -> void:
	var told := FcWalkAims.out[_aim_at + 2]
	var flags := int(told.z)
	ctx.direction = FcWalkAims.out[_aim_at]
	ctx.speed = told.x
	ctx.airborne = (flags & FcWalkAims.AIRBORNE) != 0
	ctx.crouched = (flags & FcWalkAims.CROUCHED) != 0
	ctx.sliding = (flags & FcWalkAims.SLIDING) != 0
	ctx.wall_running = (flags & FcWalkAims.WALL_RUNNING) != 0
	ctx.extra[&"strafe"] = told.y
	FcWalkAims.used += 1


## [method _weapon_context]'s kept context: nothing holds one past its tick.
var _full_ctx := GSWeaponContext.new()


## [member _full_ctx] with every field [method _weapon_context] does not write back at a new context's value.
func _refilled_context() -> GSWeaponContext:
	var ctx := _full_ctx
	ctx.index = 0
	ctx.charge = 1.0
	ctx.held_ticks = 0
	ctx.aiming = false
	ctx.replayed = false
	ctx.sprint_blocks_aim = false
	return ctx



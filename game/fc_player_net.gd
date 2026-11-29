extends GSNetBehaviour

const FcContent := preload("fc_content.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNetCarry := preload("fc_net_carry.gd")
const FcNetPullNative := preload("fc_net_pull_native.gd")
const FcNetPullWeapons := preload("fc_net_pull_weapons.gd")
const FcNetCommand := preload("fc_net_command.gd")
const FcPlayer := preload("fc_player.gd")

## The thirty lines gs-player-controller and gs-combat each say belong in the game.
##
## [b]Neither addon may name a gs-net class.[/b] A script that so much as mentions a
## missing [code]class_name[/code] fails to parse and takes every script that
## references it down with it, so gs-player-controller has to compile with gs-core
## alone. What each addon ships instead is a [code]*NetSync[/code] class describing
## what to replicate as data — property names, and type names as strings. Resolving
## those strings against [code]GSNetVar.Type[/code] is this file's job, and it is the
## only place in game-fatal-contact where the two halves meet.
##
## One behaviour rather than two, because one entity is one player: a second behaviour
## would mean a second set of per-peer baselines and a second declaration block on the
## wire for state that always changes together.

## The player this replicates. Set by [FcNetBridge] before registration.
var player: FcPlayer = null

## The bridge, so the authority can drive the whole game exactly once per tick.
## Typed as its native base on purpose: a typed reference back to the bridge closes a preload
## cycle, and GDScript never frees the parser trees of scripts in a cycle (CI perf-smoke mem_mb).
var bridge: Node = null

## Whether a bot's replicated copy is filled only on the ticks a snapshot is written. Its properties are read by nothing but the snapshot (and the history recorded with it): nobody
## predicts a bot, so nothing pushes them back into its simulation. Off is the old every-tick copy, for headless_bot_pull, which holds the two to the same sim and the same snapshots.
static var skip_idle_pull := true

## Whether [method pull] keeps the last view and velocity when the new ones would go out on the wire as the same
## codes (`sv_net_hold_subquantum`, default on). gs-net marks a property dirty on any change of its raw value, so a
## yaw that moved a twentieth of a 12-bit step was written again, bits identical to what every receiver already
## had: on dm_atrium at 64 players, 61% of pitch writes, 8% of yaw and 7% of velocity (tools/net_probe.gd
## --fields). Holding the old value keeps what each receiver decodes exactly as it was, just without
## the repeat. Only the observer's copy is held: the owner rewinds from [member net_exact], and the lag-comp
## history records the node, not these properties. Position is never held: the server reads it back.
static var hold_subquantum := true

## gs-net API 22's GSNetIdentity.interest_aim, looked up once (older gs-net has no aim cone).
static var _has_interest_aim: bool = _script_has(GSNetIdentity, &"interest_aim")


static func _script_has(script: Script, property: StringName) -> bool:
	for entry: Dictionary in script.get_script_property_list():
		if StringName(entry["name"]) == property:
			return true
	return false

# --- Movement, from GSFpsNetSync.state_specs() ---
var net_position: Vector3 = Vector3.ZERO
var net_velocity: Vector3 = Vector3.ZERO
var net_yaw: float = 0.0
var net_pitch: float = 0.0
var net_crouch: float = 0.0
var net_flags: int = 0
var net_modifiers: int = 0

## Slide, slide cooldown and wall-run timers in 1/7680 s, to the owner alone: above 66 Hz the coarse
## net_flags fields round a rewind half a code off ([method GSFpsNetSync.rewind_specs2], API 24).
var net_timers2: int = 0

## The owner's own movement exactly: position, velocity and crouch as float32, to the
## owning client alone (a [code]PACKED_FLOAT32[/code] of [constant EXACT_FLOATS]).
##
## [b]Why the quantised copy above is not enough to rewind from[/b]. A predicting
## client rewinds to the snapshot and replays its unacknowledged commands, and the replay only
## lands where the server did if it starts where the server was. `net_position` is a 1 cm grid
## and `net_velocity` 5 cm/s steps, and the motor is not smooth in either near a wall, a step
## or the floor's skin: half a centimetre is the difference between touching a wall and not,
## standing on a tread and walking into its face, grounded and falling for a tick. Replaying
## from the quantised state diverged on 594 of 994 rewinds round dm_atrium in a headless probe
## (1 of 994 from the exact one), so nearly every snapshot was replayed and corrected and the
## next replay started from a quantised state again. dm_box hid it: running flat in the open
## touches nothing. Finer quantisation only shrinks it (20 of 994 at a quarter of a millimetre),
## because the slack the match is judged with shrinks with it.
##
## Owner-only, because nobody else rewinds this player: observers interpolate the quantised
## copy as before. A [code]PackedFloat32Array[/code] so the match is exact (gs-net compares a
## custom property after a round trip), and declared here rather than in gs-player-controller
## so the declaration comes from the pack on both ends, whatever addon the client's shell has.
var net_exact: PackedFloat32Array = PackedFloat32Array()

const EXACT_FLOATS := GSFpsNetSync.EXACT_FLOATS

# --- Health from GSCombatNetSync, weapons from GSWeaponNetSync ---
var net_health: int = 0
var net_armour: int = 0
var net_alive: bool = false
var net_slot: int = 0
## The held weapon's selector mode, for everyone so a remote click can be heard.
var net_fire_mode: int = 0
## The held gun's attachments (`GSWeaponNetSync.fitting_specs`): everybody's, so a watcher sees the suppressor.
var net_fitted: int = 0
var net_magazine: int = 0
var net_reserve: int = 0

# --- fc-weapons' four, from AwWeaponNet.specs() ---
var net_fire_seq: int = 0
var net_fire_kind: int = 0
var net_reloading: bool = false
var net_switching: bool = false
var net_charge: int = 0

# --- Which weapon, and what is carried ---

## The weapon in hand, as `FcContent.weapon_index`. Everybody's.
##
## [b]`net_slot` cannot say this, and could while there were four weapons.[/b] A slot is
## where a weapon is carried, and the pack puts nine primaries in slot 3; a watcher told
## "slot 3" knows somebody is holding a rifle-shaped thing and not which one to draw. Five
## bits, and nothing on a tick it did not change.
var net_weapon: int = 0

## Everything carried, one bit per weapon (`FcContent.carry_mask`). OWNER ONLY.
##
## What fills a connected client's own arsenal, which nothing did. Owner-only for the
## ammunition's reason: what somebody else is carrying in the slots they are not holding
## is information an opponent should not have.
var net_carry: int = 0

# --- An administrator's marks, from FcModTools ---

## `FcPlayer.blinded`. Owner only: see [method _register_net_vars].
var net_blind: bool = false

## The challenge bar's achievement (+1, so 0 is none) and progress. The owner's alone: what a
## player is working towards is nobody else's business.
var net_challenge: int = 0
var net_challenge_value: int = 0

## The app's points for this player (`FcPlayer.app_points_on`, `app_points`), read by the server
## from the site's signed grant (fc_app_wiring.gd). The owner's alone, and server-driven: a client
## never has a balance of its own to predict, so the HUD shows only what the server read.
var net_app_points_on: bool = false
var net_app_points: int = 0

## `FcPlayer.beacon`. Everybody's.
var net_beacon: bool = false
## Spawn-protection bubble on this player (see FcPlayer.protected_view). Everybody.
var net_protected: bool = false
## Spawn protection on this player, bubble or not (see FcPlayer.invulnerable_view). Everybody.
var net_invulnerable: bool = false
## [member FcPlayer.flashlight], everybody's: each client draws the beam.
var net_flashlight: bool = false

## The last command received, retained.
##
## [b]Retained rather than cleared, and that is the documented behaviour of a starved
## tick.[/b] A player whose input packet was lost should keep moving in a straight
## line rather than stopping dead and jerking forward when the next one arrives.
## [GSFpsController.simulate_tick] says the same thing about its own
## [code]current_command[/code]; holding it here means a netted player gets that
## behaviour through [method FcGame.tick], which substitutes a zeroed command for a
## player with no entry.
var last_move: GSFpsCommand = GSFpsCommand.new()
var last_fire: GSWeaponCommand = GSWeaponCommand.new()

## The newest command's view lag in ticks, or -1; see [member FcNetCommand.view_lag_q].
var last_view_lag: float = -1.0

## The newest command's snapshot bracket, ticks back from its tick and span; see
## [member FcNetCommand.view_back]. -1 for none.
var last_view_back: int = -1
var last_view_span: int = 0

## The tick the view lag and bracket above were measured for, or -1. The server repeats a command over a tick
## whose packet was lost: the lag still holds for that tick (shots and collision use it as it is), the
## bracket's two snapshot ticks stay where they were ([method FcNetBridge.remote_feet]).
var last_view_tick: int = -1

## The tick the client drew the view lag, bracket and targets above against: the command's own tick (or a late
## shot's press tick), never the tick the server happened to apply it on. Shots rewind to exactly this
## (`base - lag`, bracket `base - back`), so a command applied late or repeated is still traced against the frame
## the shooter saw. -1: none (bots, or no command yet).
var last_view_base: int = -1

## The newest firing command's targets drawn across a sample pair of their own, `{net_id: Vector2i(older, newer)}` in absolute ticks
## ([method FcNetCommand.view_target_pairs]), and the tick they were measured for: a command repeated over a lost packet keeps the pairs, which no longer name what was drawn.
var last_view_targets: Dictionary = {}
var last_view_targets_tick: int = -1
## A late shot taken on [member late_fire_on_tick] was the shooter's tap on [member late_fire_tick] (server side, -1: none):
## its HIT names that tick, the one the shooter's client drew the shot on ([method shot_tick_of]).
var late_fire_tick: int = -1
var late_fire_on_tick: int = -1


## The tick the shooter fired [param shot] on as their client knows it: the server tick it was traced on, or for a late
## shot the command tick it was pressed on.
func shot_tick_of(shot: GSShot) -> int:
	if shot == null:
		return -1
	if late_fire_on_tick >= 0 and shot.tick == late_fire_on_tick:
		return late_fire_tick
	return shot.tick

## Newest tick whose state this behaviour has adopted. Client side, for reconciliation.
var last_state_tick: int = -1

## The first authoritative state this behaviour adopted (emitted once). A joining client's own player is alive at the map origin until it, so the client keeps its loading cover up until this.
signal first_state_applied()

## The newest tick this client has simulated, so a replayed one can be told from it.
var _newest_simulated: int = -1

## The declarations [member hold_subquantum] compares through, kept by [method _register_net_vars].
var _velocity_var: GSNetVar = null
var _yaw_var: GSNetVar = null
var _pitch_var: GSNetVar = null
## The movement pull through gs-sim, and the widths it holds through (fc_net_pull_native.gd).
var _native_pull := FcNetPullNative.new()
## A person's carry mask, kept until his arsenal changes (fc_net_carry.gd).
var _carry := FcNetCarry.new()


func _register_net_vars() -> void:
	for spec in GSFpsNetSync.state_specs():
		var declaration := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			declaration.bits(int(spec["bits"]))

		if bool(spec["interpolated"]):
			declaration.interpolated()

		if spec["property"] == &"net_crouch":
			# GSNetVar's default quantisation range is -1..1 and the crouch fraction is 0..1, so half the codes
			# would encode a value the property cannot hold. Six bits over the real range is the ~1.5% the spec's
			# comment claims; over the default range it would be 3%.
			declaration.range_of(0.0, 1.0)

		match spec["property"]:
			&"net_velocity":
				_velocity_var = declaration
			&"net_yaw":
				_yaw_var = declaration
			&"net_pitch":
				_pitch_var = declaration

	# Owner-only exact slide / wall-run timers: GSFpsNetSync.pull writes and push prefers it when declared.
	for spec in GSFpsNetSync.rewind_specs2():
		replicate(spec["property"], GSNetVar.Type[spec["type"]]).bits(int(spec["bits"])).to_owner_only()

	# The pack's `all_specs()` is gs-weapon's three plus its own four, and is the one call
	# its README asks a game to make: concatenating the halves by hand is how a game forgets
	# the second one and has weapons that are silent for everybody but their owner.
	for spec in GSCombatNetSync.specs() + AwWeaponNet.all_specs() + AwWeaponNet.charge_specs() + GSWeaponNetSync.fire_mode_specs(false) + GSWeaponNetSync.fitting_specs():
		var declaration := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			declaration.bits(int(spec["bits"]))

		# Never true for any of these today, and read rather than assumed: a counter
		# interpolated is a shot that half happened.
		if bool(spec.get("interpolated", false)):
			declaration.interpolated()

		if bool(spec["owner_only"]):
			# Not a bandwidth optimisation: exact ammunition is information an
			# opponent should not have, and a modified client that had it would know
			# when to push. Data never sent cannot be read out of a client.
			declaration.to_owner_only()

		# Watcher-only picture: the owner draws its own rig, and comparing them made every
		# snapshot replay once the owner's shot counter drifted (reconcile-weapon-fields-1).
		if spec["property"] in [&"net_fire_seq", &"net_fire_kind", &"net_charge"]:
			declaration.server_driven()

	# The owner's exact movement, to rewind from (see [member net_exact]).
	# PACKED_FLOAT32 (gs_net 20): the same bits as the custom codec it replaced, a whole-array
	# flag then the floats, and gs-sim's snapshot codec reads them natively.
	replicate(&"net_exact", GSNetVar.Type.PACKED_FLOAT32).of_length(EXACT_FLOATS).to_owner_only()

	# [b]Per-player state rather than an event, and that is what makes both of these
	# survive what an event does not.[/b] A client that joins after the admin typed
	# `beacon`, a snapshot lost on the way, a map change: each is a baseline the next
	# snapshot corrects, where an event sent once is simply missed. Two bits, and nothing
	# at all on a tick where neither changed.
	#
	# The blind goes to its owner alone. Nobody else's screen changes, and an opponent who
	# received it would know the moment somebody could not see them — the same reason the
	# ammunition above is the owner's.
	replicate(&"net_blind", GSNetVar.Type.BOOL).to_owner_only()
	replicate(&"net_challenge", GSNetVar.Type.UINT).bits(7).to_owner_only()
	# Server-driven: achievement progress, which the owner's simulation never computes.
	replicate(&"net_challenge_value", GSNetVar.Type.UINT).bits(16).to_owner_only().server_driven()
	replicate(&"net_beacon", GSNetVar.Type.BOOL)
	replicate(&"net_flashlight", GSNetVar.Type.BOOL)
	replicate(&"net_protected", GSNetVar.Type.BOOL)
	replicate(&"net_invulnerable", GSNetVar.Type.BOOL)

	replicate(&"net_weapon", GSNetVar.Type.UINT).bits(FcContent.WEAPON_INDEX_BITS)
	replicate(&"net_carry", GSNetVar.Type.UINT).bits(FcContent.carry_bits()).to_owner_only()
	# Appended last, so every var above keeps its place. VARINT: a balance has no ceiling here.
	replicate(&"net_app_points_on", GSNetVar.Type.BOOL).to_owner_only().server_driven()
	replicate(&"net_app_points", GSNetVar.Type.VARINT).to_owner_only().server_driven()


# --- Input -----------------------------------------------------------------

## Takes one tick of a peer's intent. Server side, and the replay half of
## reconciliation.
##
## Already sanitised: [method GSNetManager._apply_input] calls
## [method GSNetInput.sanitise] before this runs, on the server, because everything
## in it came from a client.
func _net_apply_input(input: GSNetInput, _tick: int) -> void:
	var command := input as FcNetCommand

	if command == null:
		return

	# Whether the trigger was down on the last command applied (or repeated over starved ticks), for a late release below.
	var was_held := last_fire != null and last_fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK)
	last_move = command.move
	last_fire = command.fire
	last_view_lag = command.view_lag_ticks()
	last_view_back = command.view_back
	last_view_span = command.view_span
	last_view_tick = _tick
	last_view_base = command.tick
	if not command.view_targets.is_empty():
		last_view_targets = command.view_target_pairs()
	elif not last_view_targets.is_empty():
		last_view_targets = {}
	last_view_targets_tick = command.tick
	if player != null and identity != null and identity.is_authoritative:
		player.fire_weapon = command.weapon

	# A shot whose own command came after its tick fires on this one, aimed where the shooter drew.
	if bridge != null and identity != null and identity.is_authoritative and identity.owner_peer_id != 0:
		var late: Array = bridge.take_late_fire(identity.owner_peer_id, _tick, command)
		# A release whose own command came late ends a trigger gs-net held over the starved ticks: a weapon that fires on
		# release fires now, and it is the shot the shooter's client fired on the release's tick, aimed and drawn there.
		if late.is_empty() and was_held:
			late = bridge.take_late_release(identity.owner_peer_id, _tick, command)
		if not late.is_empty():
			last_fire = late[0]
			last_view_lag = late[1]
			last_view_back = late[2]
			last_view_span = late[3]
			player.late_fire_aim = Vector2(late[4], late[5])
			player.late_fire_behind = maxi(0, _tick - int(late[7]))
			player.fire_weapon = int(late[8])
			last_view_targets = late[6]
			last_view_targets_tick = _tick
			# take_late_fire already moved the lag and bracket to this tick.
			last_view_base = _tick
			late_fire_tick = int(late[7])
			late_fire_on_tick = _tick


# --- Simulation ------------------------------------------------------------

## Advances this player by one tick, on whichever machine is entitled to.
##
## [b]The two sides do not take the same route, and they must not.[/b]
##
## On the authority the whole game has to tick as one: [method FcGame.tick] moves
## everybody, then resolves every shot against the world as it is after everyone has
## moved, then ticks the match. Simulating one player here and resolving their shot
## before the next player has moved would put half a tick of movement — fifteen
## centimetres at Fatal Contact speeds — between the shot and its target. So the first
## behaviour to reach this on a given tick drives the entire game, and the rest find
## it already done and only copy their own state out.
##
## On a predicting client there is exactly one predicted player — this one — so
## calling [method FcPlayer.simulate_tick] directly is not a shortcut, it is the
## whole of what a client is entitled to compute. Its shots are discarded: the server
## resolves hits, and a client that resolved its own would be a client that decides
## whether it hit.
func _net_simulate(tick: int, delta: float) -> void:
	if player == null:
		return

	if identity != null and identity.is_authoritative:
		if bridge != null:
			bridge.ensure_game_ticked(tick)
	else:
		_predict(tick, delta)

	# A bot's copy between snapshots is read by nobody: at 66 ticks and 33 snapshots, half
	# of 31 bots' pulls a tick were thrown away. A person's is never skipped: _pull_exact
	# puts his simulation itself back through float32 every tick, as his client's replay does.
	if skip_idle_pull and bridge != null and _server_owned() and not bridge.snapshot_due():
		return
	var t_pull := Time.get_ticks_usec()
	pull()
	FcFrameProbe.add(&"srv_netpull", t_pull)


## One predicted tick, which may be a replay.
##
## [b]A replay is marked, and it never was.[/b] gs-net's predictor reconciles by calling
## [method _net_simulate] again for every unacknowledged tick, exactly as it called it the
## first time; nothing in the call says which is which. Unmarked, every use inside the
## replayed window emitted `used` again — so the client heard its own shot, saw its flash
## and kicked its view once per snapshot that covered it, which at 64 ticks and a tenth of
## a second of latency is several times per shot. `AwWeaponRig.begin_replay` is the
## pack's switch for exactly this: the simulation re-runs and the drawing does not.
##
## The movement is marked too (`GSFpsController.begin_replay`), and without it
## every replayed tick re-emitted the controller's own signals and re-counted
## its statistics. The wall moves found it, one wall run heard six times and one wall
## jump seven over 20% loss (`headless_lossy`); the slide's and the dash's signals and the
## jump count had the same fault with nothing listening closely enough to say.
##
## Which ticks are replays is the predictor's word (`net_replaying`, gs-net API 23), not
## the tick's: after the clock snaps back (a lead given back, a re-anchored timeline) the
## next fresh ticks are below the newest one simulated. Read off the tick, they were taken
## for replays until the clock passed its old lead again, with the rig's presentation and
## the weapon's signals held the whole while: a knife stayed in
## the hand after its throw, under a HUD already reading PISTOL, until the next left click.
## A gs-net without the flag still gets the old reading.
func _predict(tick: int, delta: float) -> void:
	var replaying := is_replay(tick)
	var controller := player.controller

	# The weapon's clocks (cadence, use count, the in-hand bloom) as they were before each tick, put back at a replay's
	# first tick as the movement is (gs-weapon 62): replayed from the newest state, each replay shed the bloom of ticks
	# already shed and refused uses the first pass made, and the cone a shot was drawn in drifted from the server's.
	var arsenal := player.arsenal
	if arsenal != null and arsenal.has_method(&"rollback_state"):
		var slot := tick % WEAPON_ROLLBACK_TICKS
		if replaying and (not _was_replaying or tick != _last_predicted + 1):
			var saved: Array = _weapon_rollback[slot]
			if not saved.is_empty() and int(saved[0]) == tick:
				arsenal.call(&"restore_rollback", saved[1])
		_weapon_rollback[slot] = [tick, arsenal.call(&"rollback_state")]
	_was_replaying = replaying
	_last_predicted = tick

	if replaying:
		if player.weapons != null:
			player.weapons.begin_replay()
		if controller != null:
			controller.begin_replay()

	var _outcome := player.simulate_tick(tick, delta, last_move, last_fire)

	if replaying:
		if player.weapons != null:
			player.weapons.end_replay()
		if controller != null:
			controller.end_replay()

	_newest_simulated = maxi(_newest_simulated, tick)


## Ticks of weapon clocks [method _predict] keeps for a replay to start from: two seconds at 64 Hz, past any lead.
const WEAPON_ROLLBACK_TICKS := 128
var _weapon_rollback: Array = _empty_rollback()
var _was_replaying := false
var _last_predicted := -1

static func _empty_rollback() -> Array:
	var out: Array = []
	out.resize(WEAPON_ROLLBACK_TICKS)
	out.fill([])
	return out


## Whether a replay would simulate anything: not while dead, when `simulate_tick` returns
## at once and the server's word is all there is. gs-net then keeps the rewind and skips
## the replay (`GSNetBehaviour._net_predicts`, API 10), where older ones replayed the whole
## lead on every snapshot of a death, because the server's body moves and the client's
## does not, so none of them matched.
func _net_predicts() -> bool:
	return player != null and player.health != null and player.health.alive


## Puts back each of velocity, yaw and pitch whose new value would be written as the same codes as the one it
## replaced (see [member hold_subquantum]), so gs-net does not see a change no receiver could.
func _hold_subquantum(velocity: Vector3, yaw: float, pitch: float) -> void:
	if _velocity_var != null and net_velocity != velocity and _velocity_var.wire_value(net_velocity) == _velocity_var.wire_value(velocity):
		net_velocity = velocity
	if _yaw_var != null and net_yaw != yaw and _angle_code(net_yaw, _yaw_var.bit_width) == _angle_code(yaw, _yaw_var.bit_width):
		net_yaw = yaw
	if _pitch_var != null and net_pitch != pitch and _angle_code(net_pitch, _pitch_var.bit_width) == _angle_code(pitch, _pitch_var.bit_width):
		net_pitch = pitch


## The code [method GSNetWriter.write_angle] puts on the wire for [param degrees], with its arithmetic.
## [method GSNetVar.wire_value] gives the same answer for an ANGLE through a writer and a reader built per call,
## which is two allocations per property per player per snapshot for a comparison of two integers.
static func _angle_code(degrees: float, bits: int) -> int:
	var mask := (1 << bits) - 1
	return int(roundf(fposmod(degrees, 360.0) / 360.0 * float(mask))) & mask


## Whether a tick simulated now is a replay: the predictor's flag where gs-net has one,
## else whether [param tick] was simulated before.
func is_replay(tick: int) -> bool:
	var flag: Variant = get(&"net_replaying")
	if flag != null:
		return bool(flag)
	return tick <= _newest_simulated


## Copies the simulation into the replicated properties.
func pull() -> void:
	if player == null:
		return

	# The laps only count in a recording ([member FcFrameProbe.fine]); outside one, six calls a pull were a test each.
	var fine := FcFrameProbe.fine
	var lap := FcFrameProbe.lap_start() if fine else 0
	var held_velocity := net_velocity
	var held_yaw := net_yaw
	var held_pitch := net_pitch
	if not (FcNetPullNative.enabled and _native_pull.pull(self, hold_subquantum, held_velocity, held_yaw, held_pitch)):
		GSFpsNetSync.pull(player.controller.state, self)
		if hold_subquantum:
			_hold_subquantum(held_velocity, held_yaw, held_pitch)
	lap = FcFrameProbe.lap(&"np_fps", lap) if fine else 0
	_pull_exact(player.controller.state)
	lap = FcFrameProbe.lap(&"np_exact", lap) if fine else 0
	GSCombatNetSync.pull(player.health, self)
	lap = FcFrameProbe.lap(&"np_combat", lap) if fine else 0

	# The rig's pull (gs-weapon's three, the pack's four, the knife's wind-up), with the held weapon's wire number, in
	# one gs-sim call where cvars sv_net_pull_weapons_native and sv_net_pull_content_native allow; else the script.
	var weapon_code := FcNetPullWeapons.pull_weapons(self, player.weapons, player.arsenal, player.windup)
	lap = FcFrameProbe.lap(&"np_weapons", lap) if fine else 0

	FcNetPullWeapons.pull_content(self, player.arsenal, weapon_code)
	# Owner-only, and a bot has no owner: 33 shelf scans a bot a tick for a mask nobody receives.
	if not _server_owned():
		net_carry = _carry.mask(player.arsenal)
	lap = FcFrameProbe.lap(&"np_content", lap) if fine else 0

	net_blind = player.blinded
	net_challenge = clampi(player.challenge + 1, 0, 127)
	net_challenge_value = clampi(player.challenge_value, 0, 65535)
	net_app_points_on = player.app_points_on
	net_app_points = player.app_points
	net_beacon = player.beacon
	net_flashlight = player.flashlight
	net_protected = player.protected_view
	net_invulnerable = player.invulnerable_view

	# A beaconed player is relevant to everybody, wherever they are. The beacon's whole
	# job is that the room can find this player, and a client whose interest set had cut
	# them for distance would receive neither the flag nor the position to draw it at —
	# a beacon that works everywhere except across a big map. On the authority only:
	# relevance is the server's decision, and a client's copy of the flag decides nothing.
	if identity != null and identity.is_authoritative:
		identity.always_relevant = player.beacon
		# Where this player looks, for gs-net's aim cone (FcNetAoi.aim_cone_deg): far players
		# in it keep the first ring's rate, so a scoped shot has samples to rewind against.
		if _has_interest_aim:
			identity.set(&"interest_aim", player.aim_direction())
	lap = FcFrameProbe.lap(&"np_rest", lap) if fine else 0


## Whether this player belongs to the server itself (a bot): there is no client to send owner-only state to.
func _server_owned() -> bool:
	return identity != null and identity.is_authoritative and identity.owner_peer_id == 0


## Fills [member net_exact] from the simulation; every end, every tick it pulls.
func _pull_exact(state: GSFpsState) -> void:
	# The server's own (a bot's): the copy goes to its owner alone and nobody predicts it, so
	# neither the 14 floats nor their encoding are worth a tick, 32 times a tick.
	if _server_owned():
		if net_exact.size() != 0:
			net_exact = PackedFloat32Array()
		return
	var exact := PackedFloat32Array()
	exact.resize(EXACT_FLOATS)
	exact[0] = state.position.x
	exact[1] = state.position.y
	exact[2] = state.position.z
	exact[3] = state.velocity.x
	exact[4] = state.velocity.y
	exact[5] = state.velocity.z
	exact[6] = state.crouch_fraction
	# The jump timers: a rewind that kept the client's own coyote and buffer jumped where the server did not.
	exact[7] = state.time_since_grounded
	exact[8] = state.time_since_jump
	exact[9] = state.time_since_jump_pressed
	# Not in the quantised copy: a replay that forgot the wall-run cooldown re-entered the run a
	# tick the server refused, and stamina (sv_stamina) decides whether a sprint tick moves.
	exact[10] = state.wall_run_cooldown_left
	exact[11] = state.stamina
	exact[12] = 1.0 if state.stamina_exhausted else 0.0
	exact[13] = state.stamina_delay_left
	net_exact = exact
	# Both ends go on from the float32 copy, as a rewind does: from the float64 state the next
	# server tick differed from a replay by an ulp, and every such snapshot replayed the whole lead.
	# Only a player some client predicts: a bot's planned surf rides are open-loop and miss rounded.
	if identity != null and (identity.is_predicted() or (identity.is_authoritative and identity.owner_peer_id != 0)):
		var _pushed := GSFpsNetSync.push_exact(state, net_exact)


## [method GSFpsNetSync.push] for this behaviour, which declares net_timers2 and neither net_timers nor
## net_stamina: the same writes in the same order, read as properties rather than through `get`, and the
## modifier list left alone when it is empty and the mask is zero (the usual case).
func _push_fps(state: GSFpsState) -> void:
	# Position, velocity, yaw, flags and timers2 in one call (native with GSFpsNetSync.native_pack).
	# The owner's exact copy ([member net_exact]) goes over the quantised one in the same call.
	GSFpsNetSync.push_core(state, net_position, net_velocity, net_yaw, net_flags, net_timers2, net_exact)
	state.pitch = net_pitch
	if net_exact.size() != EXACT_FLOATS:
		state.crouch_fraction = net_crouch
	if net_modifiers != 0 or not state.modifiers.is_empty():
		GSFpsNetSync.unpack_modifiers(state, net_modifiers)


## Copies received state back into the simulation. Receiving side.
##
## Runs for a remote player, where it is the only thing that moves them, and for the
## owning client, where it is the rewind half of reconciliation — the server's answer
## is adopted wholesale and [GSNetPredictor] replays every unacknowledged command on
## top of it. Everything the simulation reads has to be restored, which is why
## [GSFpsNetSync.push] takes the whole [GSFpsState] rather than a position.
func _net_state_applied(tick: int) -> void:
	if player == null:
		return

	var first := last_state_tick < 0
	last_state_tick = tick

	_push_fps(player.controller.state)
	GSCombatNetSync.push(self, player.health)
	_push_weapons()

	player.blinded = net_blind
	player.challenge = net_challenge - 1
	player.challenge_value = net_challenge_value
	player.app_points_on = net_app_points_on
	player.app_points = net_app_points
	player.beacon = net_beacon
	player.flashlight = net_flashlight
	player.protected_view = net_protected
	player.invulnerable_view = net_invulnerable

	# The controller writes its state out to the body node during simulation, and a
	# receiving client does not simulate this player. Without this the state moves and
	# the node — and so the view, the muzzle and the hitboxes hanging off it — stays
	# where it spawned.
	#
	# [b]But NOT on a predicted entity, which is the local player.[/b]
	# `GSNetManager.receive_snapshot` calls `read_state` — and therefore this — BEFORE
	# `GSNetPredictor.reconcile`, and the first thing reconcile does is read the node
	# as "what the client is showing" so it can measure the correction. Writing the
	# server's position here first makes that measurement the entire replay distance:
	# every reconciliation logs a snap, `correction_rate()` reads near 1.0, and the
	# simulation is right the whole time. game-hungario had this exact line and the
	# family's notes have named it as unfixed here ever since; nothing in this
	# repository could see it, because `headless_net` drives the bridge directly and
	# there has never been a client to feel it.
	if identity == null or not identity.is_predicted():
		player.global_position = player.controller.state.position

	if first:
		first_state_applied.emit()

	if not player.health.alive and player.hitboxes.enabled:
		# The server's word that this player is dead. `make_dead` is what takes them
		# out of play locally; leaving the hitboxes on would let a client draw hits on
		# a corpse the server has already removed.
		player.make_dead()
	elif player.health.alive and not player.hitboxes.enabled:
		player.hitboxes.enabled = true
		player.arsenal.disabled = false


## The weapon half of a snapshot, on whichever end is not the authority.
##
## [b]The owner's arsenal is made to carry what the server says it carries, and its
## ammunition corrected[/b] — before the predictor replays on top, because this hook runs
## first. Then the slot, through gs-weapon's own push. Anybody else's is drawn, not
## simulated: what they hold and how often they have used it go to the player's mirror
## fields, and `FcPlayer` hangs the gun in their hand from those.
func _push_weapons() -> void:
	if identity != null and identity.is_authoritative:
		return

	var owned: bool = identity != null and identity.is_predicted()

	if owned:
		var changed := FcContent.apply_carry_memo(player.arsenal, net_carry, _carry_memo)
		_follow_empty_hand(changed > 0)

	# The owner's own selector is predicted; only a remote copy adopts and clicks.
	# A remote copy whose inputs match the last push skips it: the push copies a fitting per call.
	var arsenal := player.arsenal
	# A remote copy that holds nothing and is not told to hold a slot it has: the push is a no-op and no
	# mode can change, which is every remote player on a client that gives them no guns.
	var idle: bool = not owned and arsenal.current() == null and (net_slot <= 0 or not arsenal.has_slot(net_slot))
	var unchanged: bool = idle or (not owned and _remote_push_unchanged())
	var clicks: bool = not owned and not unchanged and GSWeaponNetSync.fire_mode_will_change(self, arsenal)
	if not unchanged:
		GSWeaponNetSync.push(self, arsenal, not owned)
		if not owned:
			_remote_push_note()

	if owned:
		GSWeaponNetSync.correct_ammo(self, player.arsenal)
		GSWeaponNetSync.correct_fire_mode(self, player.arsenal)
		player.mirrored = false
		return

	player.mirrored = true
	player.mirror_weapon = FcContent.weapon_at(net_weapon)
	player.mirror_fire_seq = net_fire_seq
	player.mirror_fire_kind = net_fire_kind
	player.mirror_switching = net_switching
	player.mirror_charge = float(net_charge) / AwWeaponNet.CHARGE_MAX
	player.windup = player.mirror_charge if net_charge > 0 and player.mirror_weapon == &"knife" else -1.0
	player.mirror_reloading = net_reloading
	player.mirror_fitted = net_fitted
	if clicks:
		player.mirror_mode_click()


## The slot the server last said the owner holds, for [method _follow_empty_hand].
var _owner_slot_was := 0


## The owner's arsenal lowers its weapon when the server emptied the hand: a Boomerang thrower waits for the catch bare-handed (gs-weapon rule `boomerang_empty_hand`), where the carry's take alone
## would draw the next weapon. Only on the snapshot that took a weapon away or emptied the hand, so a draw the owner predicts from an empty hand is not undone while the server catches up.
func _follow_empty_hand(carry_changed: bool) -> void:
	var was := _owner_slot_was
	_owner_slot_was = net_slot
	if net_slot != 0 or not (carry_changed or was > 0):
		return
	var arsenal := player.arsenal
	if arsenal != null and arsenal.current_slot() != 0 and arsenal.has_method(&"empty_hand"):
		var _emptied: bool = arsenal.call(&"empty_hand")


## What [method GSWeaponNetSync.push] reads and writes on a remote arsenal, as of the last push: the snapshot's
## slot, mode and fitting code, and the held slot, its mode and its fitting by identity. [member _pushed_held]
## is 0 when the push could not land (a slot the arsenal lacks), so that case is always pushed again.
var _pushed_held := 0
var _pushed_slot := 0
var _pushed_mode := 0
var _pushed_fitted := 0
var _pushed_index := 0
var _pushed_fitting := 0


## [method FcContent.apply_carry_memo]'s memory of the owner's arsenal.
var _carry_memo: Array = []


func _remote_push_unchanged() -> bool:
	if _pushed_held == 0:
		return false
	var arsenal := player.arsenal
	var held := arsenal.current()
	if held == null or net_slot != _pushed_slot or net_fire_mode != _pushed_mode or net_fitted != _pushed_fitted:
		return false
	if net_slot > 0 and net_slot != arsenal.current_slot():
		return false
	var fitting := held.fitting
	return (held.get_instance_id() == _pushed_held and held.fire_mode_index == _pushed_index
		and (fitting.get_instance_id() if fitting != null else 0) == _pushed_fitting)


func _remote_push_note() -> void:
	var arsenal := player.arsenal
	var held := arsenal.current()
	if held == null or (net_slot > 0 and net_slot != arsenal.current_slot()):
		_pushed_held = 0
		return
	_pushed_held = held.get_instance_id()
	_pushed_slot = net_slot
	_pushed_mode = net_fire_mode
	_pushed_fitted = net_fitted
	_pushed_index = held.fire_mode_index
	_pushed_fitting = held.fitting.get_instance_id() if held.fitting != null else 0


## Copies the interpolated state onto the player, every frame, on a remote one.
##
## [b]Without this the interpolator's work is thrown away.[/b]
## [method _net_state_applied] runs when a snapshot arrives — 20 times a second — and it is
## the only other place these properties are read. A remote player driven only by that
## moves in 50 ms steps, with the smoothed value sitting in a property nothing reads, and
## the symptom is an interpolator that appears not to work.
##
## Deliberately not the bookkeeping half. [member last_state_tick] is what reconciliation
## rewinds to and the tick here is a *render* tick, behind the server's. gs-net does not
## call this on a predicted entity, which is why the predictor is not fought.
func _net_interpolated(_tick: int) -> void:
	if player == null:
		return
	# Deferred: this runs inside the native interpolator's apply, which holds it, and binding there re-enters it (a gdext borrow panic).
	if native_present and not _no_mirror and not _bind_queued:
		_bind_queued = true
		_bind_mirror.call_deferred()

	# Only the interpolated vars: the rest changes per snapshot, and [method _net_state_applied] pushed it.
	var state := player.controller.state
	state.position = net_position
	state.yaw = net_yaw
	state.pitch = net_pitch
	state.crouch_fraction = net_crouch
	player.global_position = state.position


## Whether gs-sim's interpolator does [method _net_interpolated]'s copy in its one call per frame ([method GSNetInterpolator.bind_mirror],
## gs-net 25) instead of calling this script per remote player. Bit-identical (gs-sim's interp_selftest); `cl_present_script 1` keeps the
## script copy, which the library-less web client always runs.
static var native_present := true

## Set once the interpolator cannot mirror (no library, an older gs-net): the script copy stays, unasked.
var _no_mirror := false
## A [method _bind_mirror] is waiting for the end of the frame.
var _bind_queued := false


## Hands this copy to the native interpolator. Called from the copy itself, so it binds only on a client, only
## for a remote player, and binds again after an interpolator clear dropped the mirror.
func _bind_mirror() -> void:
	_bind_queued = false
	if player == null or not is_instance_valid(player):
		return
	var net: Variant = bridge.get(&"net") if bridge != null else null
	var interpolator: Variant = (net as Object).get(&"interpolator") if net is Object else null
	if not interpolator is Object or not (interpolator as Object).has_method(&"bind_mirror"):
		_no_mirror = true
		return
	var pairs := {&"net_position": &"position", &"net_yaw": &"yaw", &"net_pitch": &"pitch", &"net_crouch": &"crouch_fraction"}
	_no_mirror = not bool((interpolator as Object).call(&"bind_mirror", self, player, PackedStringArray(["controller", "state"]), pairs, &"position"))


func describe() -> Dictionary:
	return {
		"player": player.player_id if player != null else 0,
		"position": net_position,
		"health": net_health,
		"alive": net_alive,
		"slot": net_slot,
		"weapon": String(FcContent.weapon_at(net_weapon)),
		"fire_seq": net_fire_seq,
		"blind": net_blind,
		"beacon": net_beacon,
		"flashlight": net_flashlight,
		"state_tick": last_state_tick,
	}

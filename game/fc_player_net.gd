extends "fc_player_net_vars.gd"

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNetApply := preload("fc_net_apply.gd")
const FcNetPullNative := preload("fc_net_pull_native.gd")
const FcNetPullOwn := preload("fc_net_pull_own.gd")
const FcNetCommand := preload("fc_net_command.gd")
const FcNetStateMirror := preload("fc_net_state_mirror.gd")
const FcOwnTick := preload("fc_own_tick.gd")
const FcPlayer := preload("fc_player.gd")
const FcWeaponRoles := preload("fc_weapon_roles.gd")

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

## Whether a remote player's [method _net_state_applied] skips pushes for state groups ([member GSNetBehaviour.state_groups]) the
## snapshot left unchanged (`cl_native_snapshot`, default on; gs-sim or gs-net marks `_changed_groups`). Off: every hook pushes
## everything. The predicted local player always does (it rewinds from it).
static var native_snapshot := true

## Hooks that skipped at least one push group since start (headless_snapshot_groups_parity reads it).
static var group_skips := 0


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
## This player's row of the server's command table, refilled every tick by [method FcNetBridge._commands].
var command_row: Array = [null, null, -1.0, -1]  # perf-lint: allow untyped_array one mixed row, refilled in place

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

## The tick the client drew the view lag, bracket and targets above against: the command's own tick (or a late shot's press tick), never the tick the
## server happened to apply it on. Shots rewind to exactly this (`base - lag`, bracket `base - back`), so a command applied late or repeated is still
## traced against the frame the shooter saw. -1: none (bots, or no command yet).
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

## The movement pull through gs-sim, and the widths it holds through (fc_net_pull_native.gd).
var _native_pull := FcNetPullNative.new()
## The tick FcNetPullBatch last pulled this player for: its own pull skips that tick, and any other pull clears it so gs-sim
## does not trust the values it wrote last.
var _batched_tick := -1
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
		last_view_targets = {}  # perf-lint: allow alloc only when targets stop, never a fresh dict a tick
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
# hot-script: chooses who ticks and who pulls, a few tests
func _net_simulate(tick: int, delta: float) -> void:
	if player == null:
		return

	if identity != null and identity.is_authoritative:
		if bridge != null:
			if bridge.settled_tick != tick:
				bridge.ensure_game_ticked(tick)
			if bridge.settled_tick == tick:
				return
	else:
		_predict(tick, delta)

	# A bot's copy between snapshots is read by nobody: at 66 ticks and 33 snapshots, half
	# of 31 bots' pulls a tick were thrown away. A person's is never skipped: the pull
	# puts his simulation itself back through float32 every tick, as his client's replay does.
	if _batched_tick == tick or not _pulls_now():
		return
	var t_pull := Time.get_ticks_usec()
	pull()
	FcFrameProbe.add(&"srv_netpull", t_pull)


## Whether this tick's pull is read by anybody (see [member skip_idle_pull]).
func _pulls_now() -> bool:
	return not (skip_idle_pull and bridge != null and _server_owned() and not bridge.snapshot_due())


## Whether [code]FcNetPullBatch.pull_all[/code] should pull this player for [param tick]: the server's copy, not yet pulled, read
## by somebody ([param due]: the bridge's [code]snapshot_due[/code], asked once for all).
func batch_wants(tick: int, due: bool) -> bool:
	return player != null and _batched_tick != tick and identity != null and identity.is_authoritative \
			and (due or not (skip_idle_pull and _server_owned()))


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
# native-twin: GSSimOwnTick.predict
func _predict(tick: int, delta: float) -> void:
	FcOwnTick.native.predict(self, tick, delta)


## gs-sim's weapon clocks before each predicted tick ([code]GSSimWeaponRollback[/code], made at the first): a replay's
## first tick puts them back, as the movement is, so it neither sheds a bloom twice nor refuses a use the first pass made.
var _weapon_rollback: RefCounted = null


## Drops the kept weapon clocks: the tick rate changed, and they are stamped at the old one.
func forget_rollbacks() -> void:
	_weapon_rollback = null


## Whether a replay would simulate anything: not while dead, when `simulate_tick` returns
## at once and the server's word is all there is. gs-net then keeps the rewind and skips
## the replay (`GSNetBehaviour._net_predicts`, API 10), where older ones replayed the whole
## lead on every snapshot of a death, because the server's body moves and the client's
## does not, so none of them matched.
func _net_predicts() -> bool:
	return player != null and player.health != null and player.health.alive


## Whether a tick simulated now is a replay: the predictor's flag where gs-net has one,
## else whether [param tick] was simulated before.
func is_replay(tick: int) -> bool:
	var flag: Variant = get(&"net_replaying")
	if flag != null:
		return bool(flag)
	return tick <= _newest_simulated


## Copies the simulation into the replicated properties, whole and in one gs-sim call. Both ends of a predicted player go
## on from the float32 copy, as a rewind does; a bot's state stays unrounded (its planned rides miss otherwise).
# native-twin: GSSimOwnPull.run
func pull() -> void:
	_batched_tick = -1
	if player != null:
		var _done: bool = FcNetPullOwn.native.run(self, FcWeaponRoles.wire_ids(), hold_subquantum, GSFpsNetSync.timer_scale)


## Whether this player belongs to the server itself (a bot): there is no client to send owner-only state to.
func _server_owned() -> bool:
	return identity != null and identity.is_authoritative and identity.owner_peer_id == 0


## The last snapshot applied left this player dead, so the next that leaves it alive is a respawn. gs-sim writes it.
var _was_dead := false

## This net's own [code]GSSimFcNetApply[/code]: it remembers the last push onto the arsenal.
var _apply: Object = FcNetApply.make()

## Copies received state back into the simulation, in one gs-sim call. Runs for a remote player, where it is all that
## moves them, and for the owning client, where it is the rewind before [GSNetPredictor] replays on top.
# native-twin: GSSimFcNetApply.run
func _net_state_applied(tick: int) -> void:
	group_skips += int(_apply.run(self, tick, native_snapshot, FcNetStateMirror.enabled, FcWeaponRoles.wire_ids(), GSFpsNetSync.timer_scale))

## Asks for the native per-frame copy of a remote player: gs-sim's interpolator writes the drawn position, yaw, pitch and crouch onto the
## player's state and node in its one call ([method _bind_mirror]). gs-net calls this only for a player that is not bound, so it copies
## nothing: until the end of the frame that binds it, [method _net_state_applied] is what placed the body.
## gs-net does not call it on a predicted entity, which is why the predictor is not fought.
func _net_interpolated(_tick: int) -> void:
	# Deferred: this runs inside the native interpolator's apply, which holds it, and binding there re-enters it (a gdext borrow panic).
	if player != null and not _no_mirror and not _bind_queued:
		_bind_queued = true
		_bind_mirror.call_deferred()


## A remote player's position that jumps further than this, in metres, between two snapshots is a respawn or a teleport, drawn at once and not interpolated
## across the gap (GSNetConfig.teleport_distance): far above what a sprint, a fall or a launch covers in one gap.
const TELEPORT_METRES := 30.0


## Sets the client's interpolator to cut a respawn teleport (the body flew through the sky across seconds of server lag). Absent in an older gs-net.
static func tune_teleport(config: Object) -> void:
	if &"teleport_distance" in config:
		config.set(&"teleport_distance", TELEPORT_METRES)  # perf-lint: allow dynamic_call once at client start, and the setting is absent in an older gs-net


## Set once the interpolator cannot mirror (no library, an older gs-net): it is not asked again.
var _no_mirror := false
## A [method _bind_mirror] is waiting for the end of the frame.
var _bind_queued := false


## Binds the player to the native interpolator. Asked for by [method _net_interpolated], so only on a client, only
## for a remote player, and again after an interpolator clear dropped the mirror.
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


## Set once the snapshot batch cannot mirror (no library, an older gs-net): the hook stays, unasked.
var _no_state_mirror := false
## A [method _bind_state_mirror] is waiting for the end of the frame.
var _state_bind_queued := false


## Hands the movement-only [method _net_state_applied] to the snapshot batch ([FcNetStateMirror]). Bound again whenever the hook runs with
## only movement changed, which a bound copy does after a guard failed or the entity was dropped from the batch.
func _bind_state_mirror() -> void:
	_state_bind_queued = false
	if player == null or not is_instance_valid(player) or identity == null:
		return
	var net: Variant = bridge.get(&"net") if bridge != null else null
	if not net is Object:
		return
	var guards := [[player.health, &"alive", true], [player.hitboxes, &"enabled", true], [self, &"_was_dead", false]]  # perf-lint: allow untyped_array passed to a Rust #[func] VarArray param (typed fails, error 1337)
	_no_state_mirror = not FcNetStateMirror.bind(self, net as Object, player, player.controller.state, guards, GSFpsNetSync.timer_scale,
			FcNetStateMirror.copies_of(player, player.health, player.arsenal.current() == null))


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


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
## [code]FcPlayer.aiming[/code] as replicated (declared in [method _register_net_vars]; gs-sim writes it
## on the server): others see the gun shouldered. A setter, so every way a snapshot writes it reaches the body.
var net_aiming: bool = false:
	set(value):
		net_aiming = value
		if player != null:
			player.mirror_aiming = value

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
## This player's row of the server's command table, refilled every tick by gs-sim's bridge tick.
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

static var _shared_work: RefCounted = null

## Both halves of a tick, a peer's command and the step, in gs-sim. The server and the predictor call it directly; the two
## methods below are for a script that calls or extends them.
var _work: RefCounted = _player_work()


static var _port_work: Object = ClassDB.instantiate(&"GSSimFcLate") if ClassDB.class_exists(&"GSSimFcLate") else null

## One object for every behaviour, or null without the library.
# native-twin: GSSimFcLate.player_work
static func _player_work() -> RefCounted:
	return _port_work.player_work(preload("fc_player_net.gd"))


func _register_net_vars() -> void:
	use_net_work(_work, "fc_player_net.gd")
	super._register_net_vars()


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


## Whether a tick simulated now is a replay: the predictor's flag where gs-net has one,
## else whether [param tick] was simulated before.
func is_replay(tick: int) -> bool:
	var flag: Variant = get(&"net_replaying")
	if flag != null:
		return bool(flag)
	return tick <= _newest_simulated


## The last snapshot applied left this player dead, so the next that leaves it alive is a respawn. gs-sim writes it.
var _was_dead := false

## This net's own [code]GSSimFcNetApply[/code]: it remembers the last push onto the arsenal.
var _apply: Object = FcNetApply.make()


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


## Set once the snapshot batch cannot mirror (no library, an older gs-net): the hook stays, unasked.
var _no_state_mirror := false
## A [method _bind_state_mirror] is waiting for the end of the frame.
var _state_bind_queued := false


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

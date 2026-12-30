@tool
## The player's simulation: one tick's movement, hit zones, the batched passes' rows and the weapons' tick, on top of
## the body's presentation ([code]fc_player_body.gd[/code]).
extends "fc_player_body.gd"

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
# native-twin: GSSimOwnTick.fit_zones
func fit_hitboxes_to_crouch(crouch: float) -> void:
	FcOwnTick.native.fit_zones(self, crouch)

## Sideways speed across the aim (positive right) that bends the wall-shot barrel; zero while wall-running, as the drawn view does.
# native-twin: GSSimOwnTick.strafe_of
static func wall_shot_strafe(state: GSFpsState) -> float:
	return FcOwnTick.native.strafe_of(state)


## Whether the rig has simulate_idle (fc-weapons API 24); the live shell pins 21, whose idle tick is simulate_tick with no context.
static var idle_tick := GSAddonApi.build_level("fc_weapons") >= 24

## Whether an idle tick hands the rig its posture as a row (fc-weapons API 33, simulate_idle_row): one native call per
## idle weapon instead of the arsenal asking idle_still and idle_posture. Bit-exact either way; off is the A/B arm.
static var idle_row_lane := GSAddonApi.build_level("fc_weapons") >= 33


## Advances the player one tick. [b]The order is not arbitrary.[/b] Movement runs first so the shot leaves from where the
## player ends the tick: half a tick of movement at Fatal Contact speeds is fifteen centimetres, which at range is a miss.
# native-twin: GSSimOwnTick.simulate
func simulate_tick(tick: int, delta: float, movement_command: GSFpsCommand, combat_command: GSWeaponCommand) -> GSWeaponOutcome:
	return FcOwnTick.native.simulate(self, tick, delta, movement_command, combat_command)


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
# native-twin: GSSimOwnTick.body
func body_delta(tick: int, delta: float, command: GSFpsCommand) -> float:
	return FcOwnTick.native.body(self, tick, delta, command)


## What this tick's controller cost before the motor (the batched loop's).
var ctl_usec := 0


## [method simulate_tick] up to the controller's tick; the game's batched loop runs the controller's two halves itself.
# native-twin: GSSimOwnTick.pre
func tick_pre(tick: int, movement_command: GSFpsCommand) -> void:
	FcOwnTick.native.pre(self, tick, movement_command)


## [method tick_pre]'s saves for a hooked player's row in gs-sim's roster fill, which reads the state's columns itself:
## [param row] at [param at] gets the 6 floats they do not hold. The ladder wish and the gate's answer come back through
## [method pre_apply].
# native-twin: GSSimOwnTick.pre_row
func pre_head(tick: int, movement_command: GSFpsCommand, row: PackedFloat64Array, at: int) -> void:
	FcOwnTick.native.pre_row(self, tick, movement_command, row, at)


## The native pass's answer for this player ([param out] at [param at]: kind, delta, wish x, wish z), applied as
## [method tick_pre]'s wish and [method body_delta]'s bookkeeping; returns the delta [method body_delta] would have.
# native-twin: GSSimOwnTick.pre_answer
func pre_apply(tick: int, out: PackedFloat64Array, at: int) -> float:
	return FcOwnTick.native.pre_answer(self, tick, out, at)


## [method simulate_tick] after the controller's tick, up to its weapons: the map's mechanics and the health. True when they tick idle through the row lane: the caller then hands
## [method tick_idle_row] the posture row (FcGame's batched loop fills every such player's in one gs-sim call).
func tick_post_head(tick: int, delta: float, combat_command: GSWeaponCommand) -> bool:
	_post_head(tick, delta)
	return _post_tail(tick, delta, combat_command)


## The hit zones and the map's volumes ([method _visit_map_volumes], which may move, hurt or kill). GSSimRosterTurn.take_headed calls it by name.
# native-twin: GSSimOwnTick.head
func _post_head(tick: int, delta: float) -> void:
	FcOwnTick.native.head(self, tick, delta)


## The command, health, muzzle and weapon lane from where the volumes left the player; true for the idle row's lane.
# native-twin: GSSimOwnTick.tail
func _post_tail(tick: int, delta: float, combat_command: GSWeaponCommand) -> bool:
	return FcOwnTick.native.tail(self, tick, delta, combat_command)


## For the parity suite: an answered lane also asks the script; [member lane_misses] counts the ones that disagree and
## the script's answer stands. Off in play. [member lane_told]: player ticks gs-sim answered, counted with it on.
static var lane_verify := false
static var lane_told: int = 0
static var lane_misses: int = 0


## gs-sim's post-head row for this player ([code]fc_post_head_pass.gd[/code]): the tick it was answered on and its
## index in [member _head_out]; the tunables revision the cached reach test and crouch ratio were made at.
var _head_tick := -1
var _head_row := 0
var _head_rev := -1
var _head_reach := false
var _head_ratio := 1.0
## The ticks [code]FcWalkRows[/code] found this player's turn settled on and quiet up to its weapon on, and where in its answer.
var _settled_tick := -1
var _quiet_tick := -1
var _settled_at := 0
## The aim gs-sim answered for this player: where, on which tick and for which pitch (`GSSimRosterWalk.stamp`).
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
## Player ticks whose row gs-sim did not answer (the body sat the tick out) and that took the fast head all the same.
static var head_script: int = 0
## The post-head pass's gate for this player on [param tick]: 1 marked clear with a body inside the prefilter's
## reaches ([method _volumes_skip]'s tests but the distance), 0 not, -1 no row (no motor or tunables).
# native-twin: GSSimOwnTick.head_gate
func head_gate(tick: int) -> float:
	return FcOwnTick.native.head_gate(self, tick)


## Notes the tick this server's switch was first seen under way, and the slot then in hand.
# native-twin: GSSimOwnTick.note_switch
func _note_switch(tick: int) -> void:
	FcOwnTick.native.note_switch(self, tick)


## The idle (or cooling, [member _cool_now]) weapon tick of a [method tick_post_head] that answered true: [param row]
## is the tick's posture row (its first 9 floats), [param still] its still flag.
# native-twin: GSSimOwnTick.idle_row
func tick_idle_row(row: PackedFloat64Array, still: bool) -> GSWeaponOutcome:
	return FcOwnTick.native.idle_row(self, row, still)


## What a weapon turn starts with: the switch it may have seen, and the weapon the client fired.
# native-twin: GSSimOwnTick.settle
func _settle_turn(tick: int) -> void:
	FcOwnTick.native.settle(self, tick)


## The whole script turn for a player whose turn was left to GSSimWorld ([member rust_turn]), which handed it back.
# native-twin: GSSimOwnTick.owed
func owed_turn(tick: int) -> GSWeaponOutcome:
	return FcOwnTick.native.owed(self, tick)


## The weapon tick of a [method tick_post_head] that answered false.
# native-twin: GSSimOwnTick.weapon
func tick_weapons(tick: int) -> GSWeaponOutcome:
	return FcOwnTick.native.weapon(self, tick)


## The kept context of a weapon tick that does more than idle, refilled in gs-sim: nothing holds one past its tick.
var _full_ctx := GSWeaponContext.new()

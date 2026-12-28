@tool
extends "fc_player_figure.gd"

## A drawn body's held gun, worked in gs-sim (`GSSimFcHeld`): what the gun is told and when, one kick per snapshot, and the shots
## waiting to be drawn. The functions here hand over to it; the recoil hooks and the kill view's flag stay. Drawing only;
## fc_player_body.gd builds and places the gun.

const ShotRecoilTrace := preload("fc_shot_recoil_trace.gd")
## This body's rebuilt burst, made on its first shot ([method _held_fired]).
var _shot_recoil: ShotRecoilTrace = null


## gs-sim's `GSSimFcHeld`, made on first use: null without the library, and no gun is told or shot drawn then.
static var _held_side: RefCounted = null


static var _port_gate: Object = ClassDB.instantiate(&"GSSimFcLate") if ClassDB.class_exists(&"GSSimFcLate") else null

# native-twin: GSSimFcLate.held_side
static func held_side() -> RefCounted:
	return _port_gate.held_side(preload("fc_player_held_gate.gd"))


## A gun not told again this frame: only what the model's own switching may have shown is hidden.
# native-twin: GSSimFcHeld.untold_now
func _held_untold(state: int) -> void:
	held_side().untold_now(self, state)


## Tells the gun's hooks [param state] (switching | reloading << 1 | aiming << 2 | shown << 3) and [param charge].
# native-twin: GSSimFcHeld.tell_now
func _tell_held(id: StringName, state: int, charge: float) -> void:
	held_side().tell_now(self, id, state, charge)


## One kick however many uses the snapshot covered, the way `AwWeaponNet.apply` does: a burst's worth of recoil in one frame reads as the gun jumping.
# native-twin: GSSimFcHeld.fire
func _held_fired(fired: int, kind: int) -> void:
	held_side().fire(self, fired, kind)


## [param aim] turned by this body's recoil burst in script: gs-sim asks for it when a script overrides a recoil hook.
func shot_turned(aim: Vector3, fired: int) -> Vector3:  # hot-script: hook a script's own recoil rules, asked by GSSimFiredQueue
	if _shot_recoil == null:
		_shot_recoil = ShotRecoilTrace.new()
	return _shot_recoil.turned(aim, held.equipped(), weapon_catalogue(), arsenal,
		controller.state if controller != null else null, fired)


## The recoil row of this body's gun [param id], asked by gs-sim when it may have changed ([method ShotRecoilTrace.load_row]).
func load_shot_row(id: StringName) -> PackedFloat64Array:
	return ShotRecoilTrace.load_row(id, weapon_catalogue(), arsenal, _fired_queue.stale)


## Starts this body's recoil burst over.
func clear_shot_burst() -> void:
	_shot_recoil = null
	if _fired_queue != null:
		_fired_queue.forget(self)


## `cl_fire_budget_us`: microseconds a frame spends drawing other bodies' shots (flash, tracer, impact, report: about 0.2 to 0.6 ms each). A snapshot
## that covers many shooters would draw every one of them in the frame it arrived, a 20 to 30 ms frame among 8 ms ones (the p95 tail at 64 bots);
## the rest wait for the next frames, a remote tracer a frame or two late being unseen. 0 (the default) draws them all at once.
static var fire_budget_usec := 0
## `cl_fire_max_wait`: frames a held shot may wait; one that waited that long is drawn whatever the budget. 0 = no limit.
static var fire_max_wait := 4
## gs-sim's `GSSimFiredQueue`, null without it ([method load_fired_queue]).
static var _fired_queue: RefCounted = null


static func load_fired_queue() -> void:
	var render: RefCounted = _render_native()
	if render == null or not ClassDB.class_exists(&"GSSimFcHeld"):
		return
	_fired_queue = ClassDB.instantiate(&"GSSimFiredQueue")
	_fired_queue.configure(WATCHED_RECOIL, Vector2(0.6, 0.1), FcPlayerTunables.eye_height_m())
	_held_side = ClassDB.instantiate(&"GSSimFcHeld")
	_held_side.setup(render, _fired_queue, FcWeaponIcons.shared, GSPlayerAnimState.DEAD, HELD_RETELL, AwWeaponNet.FIRE_SEQ_WRAP)


## Holds this frame's shots until [method flush_fired], after the figures are stepped.
# native-twin: GSSimFcHeld.open_shots
static func open_fire_batch() -> void:
	if held_side() != null:
		_held_side.open_shots()


## Draws the shots held since [method open_fire_batch], each from its gun as drawn this frame, oldest first, until
## [member fire_budget_usec] is spent; the rest stay held for the next frame (a shot held [member fire_max_wait] frames is drawn
## regardless).
# native-twin: GSSimFcHeld.flush_shots
static func flush_fired() -> void:
	if held_side() == null:
		return
	var started := Time.get_ticks_usec()
	var waiting: int = _held_side.waiting()
	_held_side.flush_shots(fire_budget_usec, fire_max_wait)
	if waiting > 0:
		FcFrameProbe.add(&"r_held_fired", started)


## For tools and tests: the unit direction this body's view angles look along (degrees, as [method GSWeaponCommand.aim_direction] reads them):
## a remote body's command is not sent, its state's angles are.
func shot_aim() -> Vector3:
	if controller == null:
		return Vector3.ZERO
	var yaw := deg_to_rad(controller.state.yaw)
	var pitch := deg_to_rad(controller.state.pitch)
	return Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)).normalized()


## [member _held_hooks] bits: the held gun has on_reloading, on_aiming, on_charge, on_fired_at (newer fc-weapons levels).
const HELD_RELOADING := 1
const HELD_AIMING := 2
const HELD_CHARGE := 4
const HELD_SHOT_AIM := 8
var _held_hooks := 0

## Whether the native gate holds this body's gun state (the script members are stale until [method _held_take_back]).
var _held_native := false
## The kill view draws this gun ([method FcPlayer.replay_gun]): the live state leaves it alone.
var replaying_gun := false

func _notification(what: int) -> void:
	# The native gate keeps a body's gun until told: a freed body is forgotten there.
	if what == NOTIFICATION_PREDELETE and _held_native and _render != null:
		_render.forget(get_instance_id())


## Takes this body's gun back from the native gate: its members become what the gate kept.
# native-twin: GSSimFcHeld.take_back
func _held_take_back() -> void:
	held_side().take_back(self)

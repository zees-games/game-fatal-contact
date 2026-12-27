extends Node

## A hit knocks the gun in your hands: it jolts away from the shot and sways back to rest, by the server's `fc_hurt_sway*`
## cvars ([FcHurtRules]). Only the view model turns, so aim and bullets are untouched. Runs only while the gun is moving.

const FcPlayer := preload("fc_player.gd")
const FcConcussion := preload("fc_concussion.gd")
const _Loops := preload("fc_side_loops.gd")

var rules: RefCounted = null
## `() -> FcPlayer`: the local player.
var local_fn: Callable = Callable()
## `() -> AwViewModel`: the gun in their hands.
var model_fn: Callable = Callable()

## A close grenade's stun, which also swims the gun.
var stun := FcConcussion.new()
## The gun's spring in GameSpice Sim.
var _spring: Object = _Loops.make_native(&"GSSimHurtSway", &"step")
var _side := 1.0


## A grenade went off at [param at]: the stun's strength for the local player, 0 to 1.
func concuss(at: Vector3, mask: int) -> float:
	var body: FcPlayer = local_fn.call() if local_fn.is_valid() else null
	if body == null or body.camera == null or not body.is_alive():
		return 0.0
	var strength: float = stun.blast(at, body.camera.global_position, body.camera.get_world_3d(), rules, mask)
	if strength > 0.0:
		set_process(true)
	return strength


## Listens to [param body]'s hits; harmless to call again.
func follow(body: FcPlayer) -> void:
	if body != null and body.health != null and not body.health.damaged.is_connected(_on_damaged):
		body.health.damaged.connect(_on_damaged)


func _ready() -> void:
	set_process(false)


## Knocks the gun for [param amount] of damage. [param side] is 1 for a shove to the right, -1 to the left.
func push(amount: float, side: float) -> void:
	if rules != null and _spring != null \
			and _spring.push(amount, side, rules.sway, rules.sway_degrees, rules.sway_sec, rules.sway_aimed):
		set_process(true)


func _on_damaged(damage: GSDamage) -> void:
	var body: FcPlayer = local_fn.call() if local_fn.is_valid() else null
	if body == null or body.camera == null:
		return
	var across := damage.direction.dot(body.camera.global_basis.x)
	# A hit with no direction of its own (a fall) shoves to alternate sides.
	_side = signf(across) if absf(across) > 0.1 else -_side
	push(damage.amount, _side)


## Runs while the gun moves or a stun lasts.
# native-twin: GSSimHurtSway.step
func _process(delta: float) -> void:
	var body: FcPlayer = local_fn.call() if local_fn.is_valid() else null
	var alive := body != null and body.is_alive()
	if not alive:
		stun.clear()
	var model: AwViewModel = model_fn.call() if model_fn.is_valid() else null
	var scoped := model != null and model.is_scoped()
	var aim := model.aim_fraction() if model != null else 0.0
	var moving: bool = _spring != null and _spring.step(delta, alive, model, aim, scoped, stun.gun)
	if not moving:
		set_process(stun.level > 0.0)

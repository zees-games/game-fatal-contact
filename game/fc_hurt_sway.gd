extends Node

## A hit knocks the gun in your hands: it jolts away from the shot and sways back to rest, by the server's `fc_hurt_sway*`
## cvars ([FcHurtRules]). Only the view model turns, so aim and bullets are untouched. Runs only while the gun is moving.

const FcPlayer := preload("fc_player.gd")
const FcConcussion := preload("fc_concussion.gd")

## Damage that knocks the gun at full strength.
const FULL_DAMAGE := 40.0
## The spring's damping ratio: under 1, so the gun swings back past rest once or twice.
const DAMPING := 0.35
## Longest spring step; a longer frame is cut into these.
const STEP_SEC := 1.0 / 120.0

var rules: RefCounted = null
## `() -> FcPlayer`: the local player.
var local_fn: Callable = Callable()
## `() -> AwViewModel`: the gun in their hands.
var model_fn: Callable = Callable()

## Degrees of pitch (x, muzzle up), yaw (y, muzzle left) and roll (z), and their rates.
var angle := Vector3.ZERO
## A close grenade's stun, which also swims the gun.
var stun := FcConcussion.new()
var rate := Vector3.ZERO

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
	if rules == null or rules.sway <= 0.0 or rules.sway_degrees <= 0.0 or rules.sway_sec <= 0.0 or amount <= 0.0:
		return
	var peak: float = rules.sway_degrees * rules.sway * lerpf(0.4, 1.0, clampf(amount / FULL_DAMAGE, 0.0, 1.0))
	var kick := peak * _stiffness() * 1.6
	rate += Vector3(kick * 0.7, -side * kick, -side * kick * 0.8)
	set_process(true)


## The spring's natural frequency, so the sway has all but died after `fc_hurt_sway_sec`.
func _stiffness() -> float:
	return 3.0 / (DAMPING * maxf(rules.sway_sec, 0.05))


## Moves the spring [param delta] seconds on; false once it is at rest.
func step(delta: float) -> bool:
	var w := _stiffness()
	var left := minf(delta, 0.1)
	while left > 0.0:
		var h := minf(left, STEP_SEC)
		rate += (-angle * w * w - rate * 2.0 * DAMPING * w) * h
		angle += rate * h
		left -= h
	# Hits in a row add up, but only so far.
	var most: float = maxf(rules.sway_degrees * rules.sway, 0.0) * 2.0
	angle = angle.clampf(-most, most)
	if angle.length_squared() < 0.0004 and rate.length_squared() < 0.04:
		angle = Vector3.ZERO
		rate = Vector3.ZERO
		return false
	return true


func _on_damaged(damage: GSDamage) -> void:
	var body: FcPlayer = local_fn.call() if local_fn.is_valid() else null
	if body == null or body.camera == null:
		return
	var across := damage.direction.dot(body.camera.global_basis.x)
	# A hit with no direction of its own (a fall) shoves to alternate sides.
	_side = signf(across) if absf(across) > 0.1 else -_side
	push(damage.amount, _side)


# hot-script: one rotation write a frame on the held gun; the stun math is GSSimConcussion's
func _process(delta: float) -> void:
	var body: FcPlayer = local_fn.call() if local_fn.is_valid() else null
	var moving := body != null and body.is_alive() and step(delta)
	if body == null or not body.is_alive():
		stun.clear()
	if not moving:
		angle = Vector3.ZERO
		rate = Vector3.ZERO
		set_process(stun.level > 0.0)
	var model: AwViewModel = model_fn.call() if model_fn.is_valid() else null
	if model == null:
		return
	# Aimed, only a share of it is left, and none through a scope.
	var share := 0.0 if model.is_scoped() else lerpf(1.0, clampf(rules.sway_aimed, 0.0, 1.0), model.aim_fraction())
	var turn := angle * share + stun.gun
	model.rotation = Vector3(deg_to_rad(turn.x), deg_to_rad(turn.y), deg_to_rad(turn.z))

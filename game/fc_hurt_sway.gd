extends GSSimFcHurtSwayNode

## A hit knocks the gun in your hands: it jolts away from the shot and sways back to rest, by the server's `fc_hurt_sway*`
## cvars ([FcHurtRules]). Only the view model turns, so aim and bullets are untouched. Runs only while the gun is moving.

const FcPlayer := preload("fc_player.gd")
const FcConcussion := preload("fc_concussion.gd")

var rules: RefCounted = null
## `() -> FcPlayer`: the local player.
var local_fn: Callable = Callable()
## `() -> AwViewModel`: the gun in their hands.
var model_fn: Callable = Callable()

## A close grenade's stun, which also swims the gun.
var stun := FcConcussion.new()
## The gun's spring in GameSpice Sim.
var _spring := GSSimHurtSway.new()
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
	if body != null and body.health != null and not body.health.damaged.is_connected(hurt):
		body.health.damaged.connect(hurt)


func _ready() -> void:
	set_process(false)

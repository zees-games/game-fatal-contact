extends RefCounted

## A grenade going off close: the ears ring, the mouse slows and the aim and the gun swim, more the nearer the blast
## (`fc_grenade_stun*`, [FcHurtRules]). The sway is worked out in gs-sim (`GSSimConcussion`); without it there is none.

const CLASS := &"GSSimConcussion"
## The blasts that concuss; a flash blinds instead, and smoke and fire have no shock.
const BLASTS: Array[StringName] = [&"frag", &"sticky", &"grenade_launcher"]

var native: Object = ClassDB.instantiate(CLASS) if ClassDB.class_exists(CLASS) else null
## What the mouse is multiplied by.
var look := 1.0
var level := 0.0
## The gun's turn, degrees of pitch, yaw and roll.
var gun := Vector3.ZERO
## Aim turn not handed out while a menu had the mouse, so the sway still gives the aim back where it was.
var _owed := Vector2.ZERO


## A blast at [param at]; the strength of the stun, 0 to 1. [param mask]: the layers that are cover against it.
func blast(at: Vector3, eye: Vector3, world: World3D, rules: RefCounted, mask: int) -> float:
	if native == null or rules == null or rules.stun <= 0.0 or rules.stun_radius <= 0.0 or rules.stun_sec <= 0.0:
		return 0.0
	var distance := eye.distance_to(at)
	if distance >= rules.stun_radius:
		return 0.0
	var covered := false
	if world != null:
		# From a little above the ground the grenade lies on.
		var ray := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.25, eye, mask)
		covered = not world.direct_space_state.intersect_ray(ray).is_empty()
	var strength: float = native.call(&"blast", distance, rules.stun_radius, covered, rules.stun_sec * rules.stun)
	level = maxf(level, strength)
	return strength


## Moves the stun a frame on; the aim's turn this frame, (yaw, pitch) radians, zero while not [param active].
# hot-script: one GSSimConcussion.step call a frame while stunned and its result unpacked; the sway is Rust, no loop.
func step(delta: float, active: bool) -> Vector2:
	if native == null or level <= 0.0:
		return Vector2.ZERO
	var got: PackedFloat64Array = native.call(&"step", delta)
	look = got[2]
	level = got[3]
	gun = Vector3(got[4], got[5], got[6])
	_owed += Vector2(got[0], got[1])
	if not active:
		return Vector2.ZERO
	var turn := _owed
	_owed = Vector2.ZERO
	return turn


func clear() -> void:
	_owed = Vector2.ZERO
	if native != null and level > 0.0:
		native.call(&"clear")
	look = 1.0
	level = 0.0
	gun = Vector3.ZERO

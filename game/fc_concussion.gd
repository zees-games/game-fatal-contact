extends RefCounted

## A grenade going off close: the ears ring, the mouse slows and the aim and the gun swim, more the nearer the blast
## (`fc_grenade_stun*`, [FcHurtRules]). The sway is worked out in gs-sim (`GSSimConcussion`), which the
## client's frame moves on (`GSSimFcClientLoop`); without it there is none.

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
	return GSSimConcussion.blast_at(self, at, eye, world, rules, mask)


func clear() -> void:
	GSSimConcussion.clear_stun(self)



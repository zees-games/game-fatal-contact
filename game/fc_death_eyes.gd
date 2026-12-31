extends RefCounted

## The view from your own dead body's eyes: the camera rides the ragdoll's head, or the head alone once it is off, with the
## angle it had on the head when you died. That head is not drawn while you look out of it; the rest of your body is. `fc_death_eyes` turns it off; it lasts as long as the death cam, so
## `cl_killview_delay` sets when the kill view takes over. Made once a death; [method pose] runs once a frame.

## The lens while it looks: the eye lies against floors and on its own chest.
const NEAR := 0.04
## The eye from the head bone, up and forward the way the player faced (level, whatever the pitch); then from a severed
## head's middle.
const EYE_UP := 0.08
const EYE_OUT := 0.1
const PIECE_UP := 0.02
const PIECE_OUT := 0.11
## A break piece this close to where the head was is the head.
const HEAD_PIECE_WITHIN := 0.22
## The health that says dead can be this far behind the kill: after it, a living player is a new life.
const SNAPSHOT_GRACE_MS := 600
const NATIVE_CLASS := &"GSSimDeathEyes"
## The bones gone from the skin while you look, first one found: with the neck go the head and all that is skinned to it.
const HIDDEN_BONES: Array[String] = ["Neck", "Head"]


var headshot := false

var _anchor: Node3D = null
var _bone := -1
var _offset := Transform3D.IDENTITY
# A severed head is a rigid body: drawn between its last two physics steps.
var _before := Transform3D.IDENTITY
var _last := Transform3D.IDENTITY
var _step := 0
var _camera: Camera3D = null
## gs-sim's `GSSimHideHead`: shrinks the bone for the skin alone. The skeleton puts a modifier's poses back once it has
## drawn, so the ragdoll and the eye riding the head read the head at full size.
var _hider: SkeletonModifier3D = null
## Meshes kept off your screen: each to its `[visible, cast_shadow]` from before.
var _hidden: Dictionary = {}
var _near_was := 0.0
var _head := Vector3.INF
var _crest: Array[Mesh] = []
## The bodies whose crest was put away.
var _bodies: Array = []
var _space: PhysicsDirectSpaceState3D = null
var _query: PhysicsRayQueryParameters3D = null
var _native: Object = null
var _until_ms := 0
var _since_ms := 0
var _seen_dead := false


## Where the head of the body drawn by [param body] is, or `Vector3.INF`. Read before the death breaks or drops it.
static func head_at(body: Node3D) -> Vector3:
	return GSSimDeathEyes.head_at(body)


## Before [param victim]'s body breaks or falls: reads where its head is, and which meshes are its crest (a mesh of its
## own, which the falling copy wears in front of the eye until [method start] hides it there).
# hot-script: once a death.
func ready_body(victim: Node) -> void:
	GSSimDeathEyes.ready_body(self, victim)


## Starts looking through [param camera] from what is left of its player: the head piece of [param broke] if the head
## came off, else the head of [param ragdoll]. False when neither is there (bodies hidden) or gs-sim is not: the view stays as it was.
# hot-script: once a death.
func start(camera: Camera3D, broke: Node3D, ragdoll: Node3D, seconds: float, was_headshot: bool) -> bool:
	return GSSimDeathEyes.start_view(self, camera, broke, ragdoll, seconds, was_headshot)


## False once the look is over: the time is up, the body is gone or its player is back.
func running(alive: bool) -> bool:
	return GSSimDeathEyes.running(self, alive)


## This frame's eye, gs-sim's; [param mask] is what the level is made of.
# native-twin: GSSimDeathEyes.pose
func pose(mask: int) -> Transform3D:
	return _native.pose(self, mask)


## Gives the lens back, and the body its head.
func stop() -> void:
	GSSimDeathEyes.stop(self)


# hot-script: once a death.
## Takes the meshes under [param head] (only those drawing one of [param which], when given) off the screen; their shadow stays.
# hot-script: once a death, a head of its own has a mesh or two.

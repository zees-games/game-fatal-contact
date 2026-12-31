extends RefCounted
## Bends each first-person glove at the wrist, so its cuff stays on the sleeve. The addon's glove ([GSViewHand]) has finger joints only: its cuff
## is one piece with the palm, so a hand turned from its forearm (30 to 60 degrees on every gun) leaves the cuff empty. This adds the wrist joint:
## a Cuff bone, the glove below the heel of the hand weighted to it, turned each frame to the forearm
## by gs-sim's `GSSimFcArms` and `GSSimFcKillScreen`, which call [method _fit] once a hand.

const GloveSkin := preload("fc_glove_skin.gd")
const BONE := "Cuff"
## Where the glove bends (metres along the hand from the wrist, + toward the fingers): all palm above the first, all cuff below the second.
const BEND_FROM := 0.018
const BEND_TO := -0.03
## The most the cuff turns from the palm, degrees: a real wrist's limit, past which the glove would fold through itself.
static var most := 80.0
## The cuff's girth and length against the glove's own: wide enough to go over the sleeve's end, which narrows to the wrist.
static var girth := 1.12
static var length := 1.25

## The weighted meshes, by the glove mesh they came from (held as the key, so it is not freed under us): a second rig shares them.
static var _meshes: Dictionary[Mesh, ArrayMesh] = {}


## The cuff's turn in the hand's frame for a forearm running along [param line] (elbow to wrist), by [param limit] degrees at most.
static func cuff_turn(line: Vector3, limit: float) -> Quaternion:
	var axis := Vector3.UP.cross(line)
	if axis.length() < 0.0001:
		return Quaternion.IDENTITY
	return Quaternion(axis.normalized(), minf(Vector3.UP.angle_to(line), deg_to_rad(limit)))


## Adds the wrist joint to a built hand: the bone, its bind and the mesh weighted to it. The bone's index, or -1 for a mesh it cannot weigh.
static func _fit(drawn: MeshInstance3D, bones: Skeleton3D) -> int:
	return GSSimFcArms.fit_cuff(preload("fc_glove_cuff.gd"), drawn, bones)


## How much of a vertex [param y] metres along the hand turns with the cuff (0 to 1).
static func cuff_share(y: float) -> float:
	return smoothstep(BEND_FROM, BEND_TO, y)

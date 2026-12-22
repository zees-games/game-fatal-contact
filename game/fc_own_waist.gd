## Keeps the cut waist of your own body under the bottom edge of the view. With only the legs drawn the body ends at the
## belly in a flat disc and a torn hem; a fixed trail by pitch showed them for any view between about 45 and 75 down
## (a tan disc in a blue fringe over the feet), and more of them the wider the field of view.
extends RefCounted

## Metres from the belly bone to the furthest hem or pouch in front of it.
const REACH := 0.2
## Degrees the bottom edge must point down before the waist can be in view at all: above it nothing is looked up.
const EDGE_FROM := 60.0
## The most the body leans back over its feet, in degrees. A lean takes the waist out of view and leaves the feet in it; sliding the body back takes both.
const LEAN_MOST := 12.0

static var _skeleton_id := 0
static var _belly := -1


## Leans [param body], just posed upright, back over its feet as far as its waist needs, and returns how far behind [param feet]
## it must stand (metres, [param trail] or more) for what the lean could not cover.
static func settle(camera: Camera3D, skeleton: Skeleton3D, body: Node3D, feet: Vector3, yaw: float, trail: float) -> float:
	var short := back(camera, skeleton, body, feet, yaw) - trail
	if short <= 0.0:
		return trail
	var tall := maxf((skeleton.global_transform * GSHumanoidIk.global_pose(skeleton, _belly).origin).y - body.global_position.y, 0.1)
	var lean := minf(atan2(short, tall), deg_to_rad(LEAN_MOST))
	body.global_basis = body.global_basis * Basis(Vector3.RIGHT, lean)
	# Measured again on the leaned body: a lean also lowers the belly, and past straight down a lower waist must stand further back.
	return maxf(trail, back(camera, skeleton, body, feet, yaw))


## How far behind [param feet] the body must stand (metres, 0 or more) for its waist to stay out of [param camera]'s view.
## [param body] is the node that is placed; its skeleton is read as last posed.
static func back(camera: Camera3D, skeleton: Skeleton3D, body: Node3D, feet: Vector3, yaw: float) -> float:
	if camera == null or skeleton == null:
		return 0.0
	var edge := -rad_to_deg(camera.global_rotation.x) + camera.fov * 0.5
	if edge < EDGE_FROM:
		return 0.0
	if skeleton.get_instance_id() != _skeleton_id:
		_skeleton_id = skeleton.get_instance_id()
		_belly = skeleton.find_bone("Abdomen")
	if _belly < 0:
		return 0.0
	var waist := feet + skeleton.global_transform * GSHumanoidIk.global_pose(skeleton, _belly).origin - body.global_position
	var from_eye := waist - camera.global_position
	var ahead := from_eye.dot(Basis(Vector3.UP, yaw) * Vector3.FORWARD)
	return maxf(ahead + REACH - edge_ahead(-from_eye.y, edge), 0.0)


## How far ahead of the eye the view's bottom edge is, [param drop] metres below it, when it points [param edge] degrees
## under the horizon; negative past straight down.
static func edge_ahead(drop: float, edge: float) -> float:
	return maxf(drop, 0.0) / tan(deg_to_rad(clampf(edge, 1.0, 179.0)))

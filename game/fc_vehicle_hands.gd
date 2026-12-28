extends RefCounted
## One drawn rider's hands on what they hold: both arms reach for the grips the vehicle's mount (a gunner) or the
## seat's meta (a handlebar: [code]{path, at}[/code]) names ([code]grips[/code]: half width, up and back from that
## node), the waist leaning in when they are too short.
## Client side, after the body is on its seat.

const RIGHT: Array[StringName] = [&"UpperArm.R", &"LowerArm.R", &"Middle1.R"]
const LEFT: Array[StringName] = [&"UpperArm.L", &"LowerArm.L", &"Middle1.L"]
## Where the elbows point, in the gun's frame: down and out.
const POLE := Vector3(0.5, -1.0, 0.0)
const WAIST := &"Abdomen"
## The most the waist leans, radians.
const LEAN := 0.8
## How far inside a straight arm the lean stops, metres: gs-sim's BRACE_SLACK.
const SLACK := 0.005

## The node a standing gunner turns with, or null.
var ring: Node3D = null
var skeleton: Skeleton3D = null
var pitch: Node3D = null
## What the gun turns on, and its yaw when it points straight out, radians.
var swivel: Node3D = null
var centre := 0.0
## The right grip in the pitch node's frame; the left one mirrors it.
var grip := Vector3.ZERO
var native: Object = null
var _figure: Object = null
var _vehicle := 0
var _seat: StringName = &""
## Upper, lower and hand bone of the right arm, then the left.
var _arms := PackedInt32Array()
var _waist := -1
var _targets := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var _poles := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])


func _init(figure: Object, vehicle: Object, seat: Object) -> void:
	_figure = figure
	_vehicle = vehicle.instance_id
	_seat = seat.id
	if not str(seat.attach_path).is_empty():
		ring = vehicle.node.get_node_or_null(seat.attach_path) as Node3D
	for mount: Dictionary in vehicle.def.meta.get("mounts", []):
		if StringName(str(mount.get("seat", ""))) != _seat or not mount.has("grips"):
			continue
		var at: Array = mount["grips"]
		grip = Vector3(float(at[0]), float(at[1]), float(at[2]))
		pitch = vehicle.node.get_node_or_null(NodePath(str(mount["pitch_path"]))) as Node3D
		if pitch != null:
			swivel = pitch.get_parent() as Node3D
			centre = deg_to_rad(float(mount.get("yaw_center_deg", 0.0)))
	# A handlebar is no gun: it turns nobody round, so there is no swivel.
	if pitch == null and seat.meta.has("grips"):
		var bar: Dictionary = seat.meta["grips"]
		var spot: Array = bar["at"]
		grip = Vector3(float(spot[0]), float(spot[1]), float(spot[2]))
		pitch = vehicle.node.get_node_or_null(NodePath(str(bar["path"]))) as Node3D
	var found: Skeleton3D = figure.skeleton()
	if found == null or pitch == null:
		return
	for named: StringName in RIGHT + LEFT:
		_arms.append(found.find_bone(named))
	if _arms.has(-1):
		return
	_waist = found.find_bone(WAIST)
	skeleton = found
	if ClassDB.class_exists(&"GSSimFigurePose") and ClassDB.class_has_method(&"GSSimFigurePose", &"brace"):
		native = ClassDB.instantiate(&"GSSimFigurePose")


## Whether this still belongs to the same body in the same seat.
func fits(figure: Object, vehicle: Object, seat_id: StringName) -> bool:
	return figure == _figure and vehicle.instance_id == _vehicle and seat_id == _seat


## Where grip [param side] (0 right, 1 left) is in the world.
func grip_at(side: int) -> Vector3:
	return pitch.global_transform * Vector3(grip.x if side == 0 else -grip.x, grip.y, grip.z)


## Leans the waist and turns both arms so the hands are on the grips.
# hot-script: two transforms and one native call for each drawn gunner, client only
func hold() -> void:
	if skeleton == null or not is_instance_valid(skeleton) or not is_instance_valid(pitch):
		return
	var into := skeleton.global_transform.affine_inverse() * pitch.global_transform
	for side in 2:
		var out := 1.0 if side == 0 else -1.0
		_targets[side] = into * Vector3(grip.x * out, grip.y, grip.z)
		_poles[side] = into.basis * Vector3(POLE.x * out, POLE.y, POLE.z)
	if native != null:
		native.brace(skeleton, _waist, _arms, _targets, _poles, LEAN)
	else:
		_brace()


# native-twin: GSSimFigurePose.brace
func _brace() -> void:
	var left := LEAN if _waist >= 0 else 0.0
	for i in 3:
		if left <= 0.0:
			break
		var pivot := GSHumanoidIk.global_pose(skeleton, _waist).origin
		var short := 0.0
		var middle := Vector3.ZERO
		for side in 2:
			var shoulder := GSHumanoidIk.global_pose(skeleton, _arms[side * 3]).origin
			var elbow := GSHumanoidIk.global_pose(skeleton, _arms[side * 3 + 1]).origin
			var hand := GSHumanoidIk.global_pose(skeleton, _arms[side * 3 + 2]).origin
			var reach := shoulder.distance_to(elbow) + elbow.distance_to(hand)
			short = maxf(short, shoulder.distance_to(_targets[side]) - (reach - SLACK))
			middle += shoulder * 0.5
		var from := middle - pivot
		var to := (_targets[0] + _targets[1]) * 0.5 - pivot
		var axis := from.cross(to)
		if short <= 0.0 or axis.length() < 0.0001 or from.length() < 0.0001:
			break
		var angle := minf(minf(from.angle_to(to), left), short / from.length())
		left -= angle
		var above := GSHumanoidIk.chain_rotation(skeleton, skeleton.get_bone_parent(_waist))
		var turn := above.inverse() * Quaternion(axis.normalized(), angle) * above
		skeleton.set_bone_pose_rotation(_waist, (turn * skeleton.get_bone_pose_rotation(_waist)).normalized())
	for side in 2:
		var upper := _arms[side * 3]
		GSHumanoidIk.two_bone_under(skeleton, [upper, _arms[side * 3 + 1], _arms[side * 3 + 2]], GSHumanoidIk.global_pose(skeleton, skeleton.get_bone_parent(upper)),
				_targets[side], _poles[side], 1.0)

extends Node
## How the joints of a falling body move, step by step (docs/real-match-review.md "Deaths"): the turn of each part against
## the part it hangs from, split into what the physics engine changed and what the ragdoll's own script or native step
## changed. Physics priority 1000, so [method _physics_process] sees the velocities after the body's step.

## Turning acceleration above which one step reads as a jerk, rad/s of change in one physics step.
const KICK := 6.0
## Numbers recorded for one joint in one tick.
const PART := 7

var body: GSPlayerRagdoll = null
var _flat: PackedFloat64Array = []  # per tick: age, landed, joints, then [constant PART] numbers a joint
var _pairs: Array = []
var _was: PackedVector3Array = []
var _now: PackedVector3Array = []
var _at: Array[Quaternion] = []
var _seen: PackedVector3Array = []
var _swerve: PackedFloat32Array = []


func _init() -> void:
	process_physics_priority = 1000


func watch(made: GSPlayerRagdoll) -> void:
	body = made
	_flat.clear()
	_pairs = []  # the last body's, freed by now
	_now.clear()
	_was.clear()
	_at.clear()
	_seen.clear()


## The velocities the engine left, before the body's own step.
func before_step() -> void:
	if body == null or not is_instance_valid(body) or body.settled:
		return
	_pairs = _joined()
	_now = _turns()
	_look()


func _physics_process(_delta: float) -> void:
	if body == null or not is_instance_valid(body) or body.settled or _now.size() != _pairs.size() or _pairs.is_empty():
		return
	var after := _turns()
	_flat.append(body.age)
	_flat.append(1.0 if body.landed else 0.0)
	_flat.append(float(_pairs.size()))
	for i in _pairs.size():
		_flat.append(float(_pairs[i][2]))
		_flat.append(after[i].length())
		_flat.append((_now[i] - _was[i]).length() if _was.size() == _now.size() else 0.0)
		_flat.append((after[i] - _now[i]).length())
		_flat.append((after[i] - _was[i]).length() if _was.size() == after.size() else 0.0)
		_flat.append(_seen[i].length() if _seen.size() == after.size() else 0.0)
		_flat.append(_swerve[i])
	_was = after


## One row a recorded tick: [age, landed, [[bone, turn, engine, own, kick, seen, swerve] a joint]].
func rows() -> Array:
	var out: Array = []
	var at := 0
	while at < _flat.size():
		var parts: Array = []
		var joints := int(_flat[at + 2])
		for i in joints:
			var from := at + 3 + i * PART
			var part: Array = [int(_flat[from])]
			for k in range(1, PART):
				part.append(snappedf(_flat[from + k], 0.01))
			parts.append(part)
		out.append([snappedf(_flat[at], 0.001), int(_flat[at + 1]), parts])
		at += 3 + joints * PART
	return out


## Peaks and totals of the watched fall: "kick" the largest change of a joint's turn in one step (rad/s), "kicks" how many
## joint steps passed [constant KICK], "engine" and "own" the largest share of each.
func summary() -> Dictionary:
	var out := {"kick": 0.0, "kicks": 0, "engine": 0.0, "own": 0.0, "rough": 0.0, "seen_kick": 0.0, "seen_kicks": 0, "seen_rough": 0.0}
	var total := 0.0
	var seen := 0.0
	var count := 0
	for row: Array in rows().slice(2):  # the first two have no step before them to compare with
		for part: Array in row[2]:
			out.engine = maxf(out.engine, part[2])
			out.own = maxf(out.own, part[3])
			out.kick = maxf(out.kick, part[4])
			out.kicks += 1 if part[4] > KICK else 0
			total += part[4] * part[4]
			out.seen_kick = maxf(out.seen_kick, part[6])
			out.seen_kicks += 1 if part[6] > KICK else 0
			seen += part[6] * part[6]
			count += 1
	out.rough = snappedf(sqrt(total / maxi(count, 1)), 0.001)
	out.seen_rough = snappedf(sqrt(seen / maxi(count, 1)), 0.001)
	return out


## The turn each joint made since the last step, read off the transforms (rad/s in the parent's frame), and how much it
## differs from the step before: what a viewer sees, whatever the velocities said in between.
func _look() -> void:
	var step := 1.0 / Engine.physics_ticks_per_second
	var at: Array[Quaternion] = []
	for pair: Array in _pairs:
		at.append(((pair[0] as Node3D).global_basis.inverse() * (pair[1] as Node3D).global_basis).get_rotation_quaternion())
	var seen := PackedVector3Array()
	_swerve.resize(at.size())
	for i in at.size():
		var spin := Vector3.ZERO
		if _at.size() == at.size():
			var turn := at[i] * _at[i].inverse()
			turn = -turn if turn.w < 0.0 else turn
			spin = Vector3(turn.x, turn.y, turn.z) * 2.0 / step
		seen.append(spin)
		_swerve[i] = (spin - _seen[i]).length() if _seen.size() == at.size() else 0.0
	_seen = seen
	_at = at


func _turns() -> PackedVector3Array:
	var out := PackedVector3Array()
	for pair: Array in _pairs:
		out.append((pair[1] as RigidBody3D).angular_velocity - (pair[0] as RigidBody3D).angular_velocity)
	return out


func _joined() -> Array:
	var named := {}
	for part: Object in body.get(&"_parts"):
		named[(part.body as Node).name] = part.body
	var out: Array = []
	for part: Object in body.get(&"_parts"):
		var joint := part.joint as Joint3D
		if joint == null or not is_instance_valid(joint) or joint.node_a.is_empty() or joint.node_b.is_empty():
			continue
		var a: Variant = named.get(joint.node_a.get_name(joint.node_a.get_name_count() - 1))
		var b: Variant = named.get(joint.node_b.get_name(joint.node_b.get_name_count() - 1))
		if a is RigidBody3D and b is RigidBody3D:
			out.append([a, b, part.role])
	return out

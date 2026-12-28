extends RefCounted
## Records every bone of a figure frame by frame and writes motion.json, which report.py and compare.py read.
## File: {"course_version": int, "clips": {segment name: {"bones": [..], "parents": [..], "from_art": bool,
##  "rest_q": [4 per bone], "rest_p": [3 per bone], "events": [[frame index, name]],
##  "frames": [{"t": float, "root": [x,y,z,yaw], "speed": float, "air": bool, "clip": the clip playing or "", "carry": the gun's sprint carry 0..1, "q": [8 floats per bone: local, world], "p": [3 per bone]}]}}}
## q and p are world space; rest_q and rest_p are the rest pose in the body's own frame (root at the origin, yaw 0).
##
## One recorder records one body. Call sample() once a drawn frame, after the figure has animated that frame.
## begin() with a name already begun goes on appending to it. A second body of the same segment goes in "<name>@2".

var _clips: Dictionary = {}
var _clip: Dictionary = {}
var _skeleton: Skeleton3D


## Starts the clip named [param clip] on [param skeleton]; the frames that follow go into it.
func begin(clip: String, skeleton: Skeleton3D) -> void:
	_skeleton = skeleton
	if skeleton == null:
		push_error("motion recorder: clip %s has no skeleton" % clip)
		_clip = {}
		return
	if _clips.has(clip):
		_clip = _clips[clip]
		return
	var bones: PackedStringArray = PackedStringArray()
	var parents: PackedInt32Array = PackedInt32Array()
	for b: int in skeleton.get_bone_count():
		bones.append(skeleton.get_bone_name(b))
		parents.append(skeleton.get_bone_parent(b))
	_clip = {"bones": bones, "parents": parents, "from_art": _from_art(skeleton), "rest_q": PackedFloat64Array(), "rest_p": PackedFloat64Array(), "events": [], "frames": []}  # perf-lint: allow all a tool, once a clip
	_clips[clip] = _clip


## Marks an input ("fire", "reload", "hit", ...) on the next frame sampled, for the report's timing table.
func event(name: String) -> void:
	if _clip.is_empty():
		return
	var events: Array = _clip["events"]
	var frames: Array = _clip["frames"]
	events.append([frames.size(), name])


## One drawn frame of the current clip. [param root] is the body's feet and facing (-Z forward).
func sample(t: float, root: Transform3D, speed: float, airborne: bool, clip: String = "", carry: float = 0.0) -> void:
	if _clip.is_empty() or not is_instance_valid(_skeleton):
		return
	_skeleton.force_update_all_bone_transforms()
	var to_world: Transform3D = _skeleton.global_transform
	var rest_q: PackedFloat64Array = _clip["rest_q"]
	if rest_q.is_empty():
		_take_rest(root.affine_inverse() * to_world)
	var q: PackedFloat64Array = PackedFloat64Array()
	var p: PackedFloat64Array = PackedFloat64Array()
	for b: int in _skeleton.get_bone_count():
		var local: Quaternion = _skeleton.get_bone_pose_rotation(b)
		var at: Transform3D = to_world * _skeleton.get_bone_global_pose(b)
		var world: Quaternion = at.basis.get_rotation_quaternion()
		q.append_array([local.x, local.y, local.z, local.w, world.x, world.y, world.z, world.w])
		p.append_array([at.origin.x, at.origin.y, at.origin.z])
	var frames: Array = _clip["frames"]
	frames.append({"t": t, "root": [root.origin.x, root.origin.y, root.origin.z, root.basis.get_euler().y], "speed": speed, "air": airborne, "clip": clip, "carry": carry, "q": q, "p": p})  # perf-lint: allow all a tool, the recorded row


## Everything recorded so far, in the file's shape.
func data(course_version: int) -> Dictionary:
	return {"course_version": course_version, "clips": _clips}


## Writes every clip to [param path]; returns an Error.
func write(path: String, course_version: int) -> int:
	var dir: int = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if dir != OK:
		return dir
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data(course_version)))
	return file.get_error()


func _take_rest(skeleton_in_body: Transform3D) -> void:
	var rest_q: PackedFloat64Array = PackedFloat64Array()
	var rest_p: PackedFloat64Array = PackedFloat64Array()
	for b: int in _skeleton.get_bone_count():
		var at: Transform3D = skeleton_in_body * _skeleton.get_bone_global_rest(b)
		var q: Quaternion = at.basis.get_rotation_quaternion()
		rest_q.append_array([q.x, q.y, q.z, q.w])
		rest_p.append_array([at.origin.x, at.origin.y, at.origin.z])
	_clip["rest_q"] = rest_q
	_clip["rest_p"] = rest_p


static func _from_art(skeleton: Skeleton3D) -> bool:
	var node: Node = skeleton.get_parent()
	while node != null:
		var value: Variant = node.get(&"from_art")
		if value != null:
			return bool(value)
		node = node.get_parent()
	return false

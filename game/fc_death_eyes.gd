extends RefCounted

## The view from your own dead body's eyes: the camera rides the ragdoll's head, or the head alone once it is off, with the
## angle it had on the head when you died. That head is not drawn while you look out of it; the rest of your body is. `fc_death_eyes` turns it off; it lasts as long as the death cam, so
## `cl_killview_delay` sets when the kill view takes over. Made once a death; [method pose] runs once a frame.

## How short of a wall or floor the eye stops, metres.
const MARGIN := 0.12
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


## Shrinks [member bone] for the skin alone: the skeleton puts a modifier's poses back once it has drawn, so the ragdoll
## and the eye riding the head read the head at full size.
class HideHead extends SkeletonModifier3D:
	var bone := -1

	# hot-script: one bone write a frame on your own body, for the death cam's length.
	func _process_modification_with_delta(_delta: float) -> void:
		get_skeleton().set_bone_pose_scale(bone, Vector3.ONE * 0.001)


## False keeps the script (the baseline a suite compares with).
static var native := true

var headshot := false

var _anchor: Node3D = null
var _bone := -1
var _offset := Transform3D.IDENTITY
# A severed head is a rigid body: drawn between its last two physics steps.
var _before := Transform3D.IDENTITY
var _last := Transform3D.IDENTITY
var _step := 0
var _camera: Camera3D = null
var _hider: HideHead = null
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
	if body == null:
		return Vector3.INF
	var skeletons := body.find_children("*", "Skeleton3D", true, false)
	for node in skeletons:
		var skeleton := node as Skeleton3D
		var bone := skeleton.find_bone("Head")
		if bone >= 0:
			return skeleton.global_transform * skeleton.get_bone_global_pose(bone).origin
	var part := body.find_child("head*", true, false) as Node3D
	return part.global_position if part != null else Vector3.INF


## Before [param victim]'s body breaks or falls: reads where its head is, and which meshes are its crest (a mesh of its
## own, which the falling copy wears in front of the eye until [method start] hides it there).
# hot-script: once a death.
func ready_body(victim: Node) -> void:
	# Its own view shrinks bones out of sight: read the head from the whole body.
	victim.call(&"_show_whole_body")  # perf-lint: allow dynamic_call once a death
	var crest: Variant = victim.get(&"_crest")  # perf-lint: allow dynamic_call once a death
	_crest.clear()
	if is_instance_valid(crest):
		var found := (crest as Node).find_children("*", "MeshInstance3D", true, false)
		found.append(crest)
		for node in found:
			if node is MeshInstance3D:
				_crest.append((node as MeshInstance3D).mesh)
	_head = head_at(victim.get(&"body_mesh"))  # perf-lint: allow dynamic_call once a death


## Starts looking through [param camera] from what is left of its player: the head piece of [param broke] if the head
## came off, else the head of [param ragdoll]. False when neither is there (bodies hidden) and the view stays as it was.
# hot-script: once a death.
func start(camera: Camera3D, broke: Node3D, ragdoll: Node3D, seconds: float, was_headshot: bool) -> bool:
	var head := _head
	if camera == null or head == Vector3.INF or not camera.is_inside_tree():
		return false
	var view := camera.global_transform.basis.orthonormalized()
	# The offset is from the heading alone: looking straight down must not put the eye in the neck.
	var level := Vector3(view.x.x, 0.0, view.x.z).normalized()
	var ahead := Vector3.UP.cross(level)
	var eye := Transform3D(view, head + Vector3.UP * EYE_UP + ahead * EYE_OUT)
	var piece := _head_piece(broke, head)
	var anchor_at := Transform3D.IDENTITY
	if piece != null:
		_anchor = piece
		_bone = -1
		anchor_at = piece.global_transform
		_hide_meshes(piece)
		eye.origin = anchor_at.origin + Vector3.UP * PIECE_UP + ahead * PIECE_OUT
	elif ragdoll != null:
		var skeleton: Skeleton3D = ragdoll.call(&"skeleton_copy")  # perf-lint: allow dynamic_call once a death
		var bone := skeleton.find_bone("Head") if skeleton != null else -1
		if bone >= 0:
			_anchor = skeleton
			_bone = bone
			anchor_at = skeleton.global_transform * skeleton.get_bone_global_pose(bone)
			_hide_bone(skeleton)
		else:
			var part := ragdoll.get_node_or_null(^"Head") as Node3D
			if part == null:
				return false
			_anchor = part
			_bone = -1
			anchor_at = part.global_transform
			_hide_meshes(part)
		# Its bones are drawn between physics steps in its own _process: before the client reads them.
		ragdoll.process_priority = -1
	else:
		return false
	_bodies = [broke, ragdoll]
	for body: Node3D in [broke, ragdoll]:
		if body != null and not _crest.is_empty():
			_hide_meshes(body, _crest)
	_offset = anchor_at.affine_inverse() * eye
	_before = anchor_at
	_last = anchor_at
	_step = Engine.get_physics_frames()
	headshot = was_headshot
	_camera = camera
	_near_was = camera.near
	camera.near = NEAR
	_space = camera.get_world_3d().direct_space_state
	_query = PhysicsRayQueryParameters3D.new()
	_query.collide_with_areas = false
	_since_ms = Time.get_ticks_msec()
	_until_ms = _since_ms + int(seconds * 1000.0)
	_native = ClassDB.instantiate(NATIVE_CLASS) if native and ClassDB.class_exists(NATIVE_CLASS) else null
	# A severed head rolls against the body it came off: the library keeps its eye out of the trunk.
	if _native != null and piece != null and ragdoll != null and _native.has_method(&"keep_out"):
		_native.call(&"keep_out", ragdoll.call(&"skeleton_copy"))  # perf-lint: allow dynamic_call once a death
	return true


## False once the look is over: the time is up, the body is gone or its player is back.
func running(alive: bool) -> bool:
	if _anchor == null or not is_instance_valid(_anchor) or not is_instance_valid(_camera):
		return false
	var now := Time.get_ticks_msec()
	if now >= _until_ms:
		return false
	if not alive:
		_seen_dead = true
		return true
	return not _seen_dead and now - _since_ms < SNAPSHOT_GRACE_MS


## This frame's eye; [param mask] is what the level is made of.
# native-twin: GSSimDeathEyes.eye
func pose(mask: int) -> Transform3D:
	_query.collision_mask = mask
	var fraction := 0.0
	if _bone < 0:
		var step := Engine.get_physics_frames()
		if step != _step:
			_step = step
			_before = _last
			_last = _anchor.global_transform
		fraction = Engine.get_physics_interpolation_fraction()
	if _native != null:
		return _native.call(&"eye", _anchor, _bone, _offset, _before, _last, fraction, _space, _query)  # perf-lint: allow dynamic_call once a frame; the library's class is only known at run time
	var at: Transform3D
	if _bone >= 0:
		var skeleton := _anchor as Skeleton3D
		at = skeleton.global_transform * skeleton.get_bone_global_pose(_bone)
	else:
		at = _before.interpolate_with(_last, fraction)
	var out := at * _offset
	_query.from = at.origin
	_query.to = out.origin
	var hit := _space.intersect_ray(_query)
	if not hit.is_empty():
		var point: Vector3 = hit["position"]
		var way := out.origin - at.origin
		out.origin = at.origin + way.normalized() * maxf((point - at.origin).length() - MARGIN, 0.0)
	return out


## Gives the lens back, and the body its head.
func stop() -> void:
	if is_instance_valid(_camera):
		_camera.near = _near_was
	_anchor = null
	if is_instance_valid(_hider):
		var skeleton := _hider.get_parent() as Skeleton3D
		skeleton.remove_child(_hider)
		# A body at rest writes no pose: without one the skin stays as it was last drawn.
		skeleton.set_bone_pose_scale(_hider.bone, skeleton.get_bone_pose_scale(_hider.bone))
		_hider.queue_free()
	_hider = null
	for key: Variant in _hidden:
		if is_instance_valid(key):
			var mesh := key as MeshInstance3D
			mesh.visible = _hidden[key][0]
			mesh.cast_shadow = _hidden[key][1]
	# A body that fell on its face was jointed after the look began, with new copies of its crest
	# that carried the shadow-only setting over.
	for body: Variant in _bodies:
		if not is_instance_valid(body) or _crest.is_empty():
			continue
		for node: Node in (body as Node).find_children("*", "MeshInstance3D", true, false):
			var mesh := node as MeshInstance3D
			if _crest.has(mesh.mesh) and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_bodies.clear()
	_hidden.clear()


# hot-script: once a death.
func _hide_bone(skeleton: Skeleton3D) -> void:
	for bone_name in HIDDEN_BONES:
		var bone := skeleton.find_bone(bone_name)
		if bone >= 0:
			_hider = HideHead.new()
			_hider.name = "HideHead"
			_hider.bone = bone
			skeleton.add_child(_hider)
			return


## Takes the meshes under [param head] (only those drawing one of [param which], when given) off the screen; their shadow stays.
# hot-script: once a death, a head of its own has a mesh or two.
func _hide_meshes(head: Node, which: Array[Mesh] = []) -> void:
	for node in head.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if _hidden.has(mesh) or not mesh.visible or (not which.is_empty() and not which.has(mesh.mesh)):
			continue
		_hidden[mesh] = [mesh.visible, mesh.cast_shadow]
		if mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			mesh.visible = false
		else:
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY


static func _head_piece(broke: Node3D, head: Vector3) -> Node3D:
	if broke == null:
		return null
	var best: Node3D = null
	var near := HEAD_PIECE_WITHIN * HEAD_PIECE_WITHIN
	for child in broke.get_children():
		var piece := child as RigidBody3D
		if piece == null:
			continue
		var d := piece.global_position.distance_squared_to(head)
		if d < near:
			near = d
			best = piece
	return best

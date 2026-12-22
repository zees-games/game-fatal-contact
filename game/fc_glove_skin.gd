extends RefCounted
## Repairs the first-person glove's skin at the finger roots. The addon's glove ([GSViewHand]) gives each vertex to its nearest finger or to the
## palm with nothing between, and its ring and pinky are one surface where their tips lean together: a closed grip tore the glove open across
## the knuckles (edges drawn out 17 times) and strung a web between those two fingers. This cuts the web, eases the roots' weights and rounds the
## finger's own joints.

## Two fingers may share a triangle below this (the web of the hand, metres from the wrist); above it, it is the remesh's bridge.
const WEB := 0.107
## The palm eases into the fingers above this; below it is the wrist's and the cuff's ([constant fc_glove_cuff.BEND_FROM] ends lower).
const PALM_FROM := 0.02
## Passes of easing, each by half toward the neighbours: 8 leaves no edge drawn out past 4 times in the rifle's grip.
const PASSES := 8
## Half width of the bend at a finger's second and last joints, metres. The addon's 3.5 mm drew the skin over the second joint out past 4 times
## when the finger closed on a narrow handle.
const BEND := Vector2(0.007, 0.0055)


## Rewrites [param arrays] (a [GSViewHand] glove's surface, weighted to [param skeleton]) in place.
static func repair(arrays: Array, skeleton: Skeleton3D) -> void:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var finger_of := PackedInt32Array()
	finger_of.resize(skeleton.get_bone_count())
	finger_of.fill(-1)
	var root_of := PackedInt32Array()
	for f in GSViewHand.FINGERS.size():
		root_of.append(skeleton.find_bone(GSViewHand.FINGERS[f] + "1"))
		for joint in ["1", "2", "3"]:
			var bone := skeleton.find_bone(GSViewHand.FINGERS[f] + joint)
			if bone < 0:
				return
			finger_of[bone] = f
	# Each vertex's share per finger: the thumb apart, index to pinky in one vector; the rest is the palm's.
	var thumb := PackedFloat32Array()
	var four := PackedVector4Array()
	thumb.resize(verts.size())
	four.resize(verts.size())
	var finger := PackedInt32Array()
	finger.resize(verts.size())
	var eased := PackedInt32Array()
	for v in verts.size():
		var share := Vector4.ZERO
		var best := 0.0
		var past_root := false
		finger[v] = -1
		for slot in range(v * 4, v * 4 + 4):
			var f := finger_of[bones[slot]]
			if f < 0 or weights[slot] <= 0.0:
				continue
			past_root = past_root or bones[slot] != root_of[f]
			if weights[slot] > best:
				best = weights[slot]
				finger[v] = f
			if f == 0:
				thumb[v] += weights[slot]
			else:
				share[f - 1] += weights[slot]
		four[v] = share
		if not past_root and verts[v].y >= PALM_FROM:
			eased.append(v)
	arrays[Mesh.ARRAY_INDEX] = _cut(arrays[Mesh.ARRAY_INDEX], verts, finger)
	_ease(arrays[Mesh.ARRAY_INDEX], eased, thumb, four)
	for v in eased:
		_write(v, thumb[v], four[v], root_of, bones, weights)
	for f in root_of.size():
		_bend(f, finger, verts, skeleton, root_of[f], bones, weights)
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights


## [param indices] without the triangles that join two fingers above the web of the hand.
static func _cut(indices: PackedInt32Array, verts: PackedVector3Array, finger: PackedInt32Array) -> PackedInt32Array:
	var kept := PackedInt32Array()
	for k in range(0, indices.size(), 3):
		var a := indices[k]
		var b := indices[k + 1]
		var c := indices[k + 2]
		if minf(verts[a].y, minf(verts[b].y, verts[c].y)) > WEB and _joined(finger[a], finger[b], finger[c]):
			continue
		kept.append(a)
		kept.append(b)
		kept.append(c)
	return kept


static func _joined(a: int, b: int, c: int) -> bool:
	return (a >= 0 and b >= 0 and a != b) or (b >= 0 and c >= 0 and b != c) or (a >= 0 and c >= 0 and a != c)


## Moves the [param eased] vertices' shares toward their neighbours' mean, [constant PASSES] times.
static func _ease(indices: PackedInt32Array, eased: PackedInt32Array, thumb: PackedFloat32Array, four: PackedVector4Array) -> void:
	var near: Dictionary[int, PackedInt32Array] = {}
	for v in eased:
		near[v] = PackedInt32Array()
	for k in range(0, indices.size(), 3):
		for side in 3:
			var a := indices[k + side]
			# The mesh is closed, so each edge is met once from either end: one direction lists every neighbour once.
			if near.has(a):
				near[a].append(indices[k + (side + 1) % 3])
	var next_thumb := thumb.duplicate()
	var next_four := four.duplicate()
	for _pass in PASSES:
		for v in eased:
			var around := near[v]
			if around.is_empty():
				continue
			var t := 0.0
			var s := Vector4.ZERO
			for n in around:
				t += thumb[n]
				s += four[n]
			next_thumb[v] = lerpf(thumb[v], t / around.size(), 0.5)
			next_four[v] = four[v].lerp(s / around.size(), 0.5)
		for v in eased:
			thumb[v] = next_thumb[v]
			four[v] = next_four[v]


## Writes a vertex's four bone slots: the palm and its three largest finger roots.
static func _write(v: int, thumb: float, four: Vector4, root_of: PackedInt32Array, bones: PackedInt32Array, weights: PackedFloat32Array) -> void:
	var share := PackedFloat32Array([thumb, four.x, four.y, four.z, four.w])
	var palm := maxf(0.0, 1.0 - thumb - four.x - four.y - four.z - four.w)
	var total := palm
	bones[v * 4] = 0
	weights[v * 4] = palm
	for slot in range(v * 4 + 1, v * 4 + 4):
		var best := 0
		for f in range(1, 5):
			if share[f] > share[best]:
				best = f
		bones[slot] = root_of[best]
		weights[slot] = share[best]
		total += share[best]
		share[best] = 0.0
	for slot in range(v * 4, v * 4 + 4):
		weights[slot] /= total


## Spreads finger [param f]'s bend over [constant BEND] round its second and last joints.
static func _bend(f: int, finger: PackedInt32Array, verts: PackedVector3Array, skeleton: Skeleton3D, root: int, bones: PackedInt32Array, weights: PackedFloat32Array) -> void:
	var second := skeleton.find_bone(GSViewHand.FINGERS[f] + "2")
	var last := skeleton.find_bone(GSViewHand.FINGERS[f] + "3")
	var to_second := skeleton.get_bone_global_rest(second).affine_inverse()
	var to_last := skeleton.get_bone_global_rest(last).affine_inverse()
	for v in verts.size():
		if finger[v] != f:
			continue
		var past := (to_second * verts[v]).y
		if past <= -BEND.x:
			continue
		var two := smoothstep(-BEND.x, BEND.x, past)
		var three := smoothstep(-BEND.y, BEND.y, (to_last * verts[v]).y)
		var slot := v * 4
		bones[slot] = root
		weights[slot] = 1.0 - two
		bones[slot + 1] = second
		weights[slot + 1] = maxf(0.0, two - three)
		bones[slot + 2] = last
		weights[slot + 2] = minf(two, three)
		bones[slot + 3] = 0
		weights[slot + 3] = 0.0

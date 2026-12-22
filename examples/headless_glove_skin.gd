extends GSGameCheckSuite
## The first-person glove closed on a grip: no edge at the finger roots drawn out past the frame gate's limit, no skin strung between two
## fingers, and the wrist joint's cuff following the forearm (fc_glove_skin.gd, fc_glove_cuff.gd). The capture gate (tools/render_viewmodel_real.gd)
## measures the same edges on a GPU; this finds a tear without one.
const GloveCuff := preload("../game/fc_glove_cuff.gd")
const FcViewArms := preload("../game/fc_view_arms.gd")
const GripCurl := preload("../game/fc_grip_curl.gd")
const MAX_EDGE_STRETCH := 4.0
## A shorter edge is drawn over nothing (the capture gate's own floor).
const MIN_EDGE := 0.002
## The repair runs once per hand as the arms are first drawn.
const MAX_REPAIR_MS := 60.0


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	for right: bool in [true, false]:
		var side := "right" if right else "left"
		var hand := GSViewHand.new()
		hand.right = right
		add_child(hand)
		if hand.mesh_instance() == null:
			hand.build()
		var drawn := hand.mesh_instance()
		var bones := drawn.get_parent() as Skeleton3D
		var grip := {&"thumb": Vector3(20, 25, 20), &"index": Vector3(30, 50, 25), &"spread": 0.0}
		grip.merge(FcViewArms.rifle_firing, true)
		hand.pose(grip)
		var before := _torn(drawn, bones)
		var from := Time.get_ticks_usec()
		var cuff := GloveCuff._fit(drawn, bones)
		var took := (Time.get_ticks_usec() - from) / 1000.0
		_check(cuff > 0, "%s hand: the wrist joint is on the glove" % side)
		var after := _torn(drawn, bones)
		_check(after.x == 0, "%s hand: a rifle grip draws no edge past %.0f times (%d, worst %.2f; the addon's own glove %d, worst %.2f)" % [side, MAX_EDGE_STRETCH, after.x, after.y, before.x, before.y])
		_check(after.z == 0, "%s hand: no skin strung between two fingers (%d triangles; the addon's own glove %d)" % [side, after.z, before.z])
		for half: float in [GripCurl.narrowest, 0.012, 0.018, GripCurl.widest]:
			var fitted := {&"thumb": Vector3(20, 25, 20), &"index": Vector3(30, 50, 25), &"spread": 0.0}
			for digit: StringName in GripCurl.SEGMENTS:
				fitted[digit] = GripCurl.curl(GripCurl.SEGMENTS[digit], GripCurl.palm + 2.0 * half + GripCurl.finger)
			hand.pose(fitted)
			var closed := _torn(drawn, bones)
			_check(closed.x == 0, "%s hand: closed on a handle %.0f mm wide, no edge past %.0f times (%d, worst %.2f)" % [side, half * 2000.0, MAX_EDGE_STRETCH, closed.x, closed.y])
		_check(_whole(drawn.mesh), "%s hand: every vertex's weights add up to one" % side)
		_check(took <= MAX_REPAIR_MS, "%s hand: repaired in %.1f ms" % [side, took])
		hand.queue_free()
	var sleeves := FcViewArms.body_sleeves.duplicate()
	sleeves[&"every other body"] = PackedColorArray([FcViewArms.SLEEVE_DRAB] + FcViewArms.CAMO_DRAB)
	for body: StringName in sleeves:
		var least := 1.0
		for tone: Color in sleeves[body]:
			least = minf(least, tone.v)
		var odd := 0
		for tone: Color in sleeves[body]:
			odd += int(tone.b > tone.g or tone.g < tone.r * 0.84 or (tone.r - tone.b) > tone.r * 0.4)
		if FcViewArms.body_sleeves.has(body):
			_check(odd == 0, "%s: every sleeve tone is an olive or tan of its own trousers, none teal or orange (%d odd)" % [body, odd])
		_check(least >= FcViewArms.SLEEVE_TONE_LEAST, "%s: no sleeve tone reads as a black hole (darkest %.2f, at least %.2f)" % [body, least, FcViewArms.SLEEVE_TONE_LEAST])
	for half: float in [GripCurl.narrowest, 0.012, 0.018, GripCurl.widest]:
		var bends := GripCurl.trigger(Vector3(22, 48, 18), GripCurl.palm + half)
		_check(bends.x <= 10.0 and bends.y >= 40.0, "on a handle %.0f mm wide the trigger finger runs along the gun and hooks to the trigger (%s)" % [half * 2000.0, bends])
	_check(GloveCuff.cuff_turn(Vector3.UP, 80.0).is_equal_approx(Quaternion.IDENTITY), "a straight wrist leaves the cuff alone")
	var bent := GloveCuff.cuff_turn(Vector3(0, 1, 1).normalized(), 80.0) * Vector3.UP
	_check(bent.is_equal_approx(Vector3(0, 1, 1).normalized()), "a bent wrist runs the cuff along the forearm")
	_check(absf(rad_to_deg(GloveCuff.cuff_turn(Vector3(0, -1, 0.1).normalized(), 80.0).get_angle()) - 80.0) < 0.1, "the cuff stops at a wrist's limit")
	_report()


## (edges past the limit, worst stretch, triangles joining two fingers past the web), the glove skinned as it is posed now.
func _torn(drawn: MeshInstance3D, bones: Skeleton3D) -> Vector3:
	var arrays := drawn.mesh.surface_get_arrays(0)
	var rest: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var ids: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var binds: Array[Transform3D] = []
	for i in drawn.skin.get_bind_count():
		var bone := drawn.skin.get_bind_bone(i)
		if bone < 0:
			bone = bones.find_bone(drawn.skin.get_bind_name(i))
		binds.append(bones.get_bone_global_pose(bone) * drawn.skin.get_bind_pose(i))
	var posed := PackedVector3Array()
	var finger := PackedInt32Array()
	for v in rest.size():
		var at := Vector3.ZERO
		var held := -1
		var best := 0.0
		for slot in range(v * 4, v * 4 + 4):
			at += binds[ids[slot]] * rest[v] * weights[slot]
			var f := _finger(bones.get_bone_name(ids[slot]))
			if f >= 0 and weights[slot] > best:
				best = weights[slot]
				held = f
		posed.append(at)
		finger.append(held)
	var out := Vector3.ZERO
	for k in range(0, indices.size(), 3):
		var fingers := {}
		var low := INF
		for side in 3:
			var a := indices[k + side]
			var b := indices[k + (side + 1) % 3]
			var length := rest[a].distance_to(rest[b])
			low = minf(low, rest[a].y)
			if finger[a] >= 0:
				fingers[finger[a]] = true
			if a < b and length >= MIN_EDGE:
				var ratio := posed[a].distance_to(posed[b]) / length
				out.x += 1.0 if ratio > MAX_EDGE_STRETCH else 0.0
				out.y = maxf(out.y, ratio)
		if fingers.size() > 1 and low > GloveCuff.GloveSkin.WEB:
			out.z += 1.0
	return out


func _finger(bone: String) -> int:
	return GSViewHand.FINGERS.find(StringName(bone.left(-1)))


func _whole(mesh: Mesh) -> bool:
	var weights: PackedFloat32Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_WEIGHTS]
	for v in range(0, weights.size(), 4):
		if absf(weights[v] + weights[v + 1] + weights[v + 2] + weights[v + 3] - 1.0) > 0.01:
			return false
	return true

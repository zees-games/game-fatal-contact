extends RefCounted
## headless_viewarms' grip width measure: how wide the drawn grip is under each closed finger, and how the finger lies on its far face,
## in the hand's own metres. The wrap check only bounds how far a tip is off the grip's line, so a tip sunk in the grip passed it and
## the eye saw a row of loose ovals instead of fingers.

const FINGERS: Array[StringName] = [&"middle", &"ring", &"pinky"]
## Half the window along the palm normal, about the grip point, the grip's faces are looked for in.
const WINDOW := 0.045
## The widest a drawn handle may be in the hand: the hip fit draws a short gun nearer to the same length on screen, and the
## derringer's handle came out 79 mm across, four times its own, with the fingertips sunk in it.
const WIDEST := 0.065
## The widest a grenade's body may be: a round one is held in a bigger loop than a handle, but the first ones were drawn 0.09-0.23 m long at the
## eye and filled the hand and the corner of the screen. The widest real body here is 68 mm, its lever a centimetre more.
const WIDEST_ROUND := 0.082
const ROUND: Array[StringName] = [&"frag", &"sticky", &"flash", &"smoke", &"incendiary"]


## Finger name to [the grip's near face, its far face, the tip], each along the palm normal from the wrist (INF where the grip has none there).
static func measure(client: Node, tris: PackedVector3Array) -> Dictionary:
	var arms: Node3D = client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var hand: GSViewHand = held.hands()[0]
	var cam := (client.get("player").camera as Camera3D).global_transform
	# The gun is drawn `_depth` times further off about the eye than the arms stand (the same pixels): brought back to them.
	var k: float = arms.get(&"_depth")
	var to_hand := hand.global_transform.affine_inverse() * cam * Transform3D(Basis.from_scale(Vector3.ONE / k), Vector3.ZERO) * cam.affine_inverse()
	var local := to_hand * tris
	var grip: GSViewGrip = arms.get(&"_grip")
	var centre := hand.global_transform.affine_inverse() * grip.grip_world()
	var out := {&"centre": centre}
	for finger in FINGERS:
		var tip := hand.tip(finger)
		var faces := Vector2(INF, -INF)
		for along: float in [-0.012, 0.0, 0.012]:
			var hit := _faces(local, Vector2(tip.x, centre.y + along), centre.z)
			faces = Vector2(minf(faces.x, hit.x), maxf(faces.y, hit.y))
		var at_tip := _faces(local, Vector2(tip.x, tip.y), centre.z)
		out[finger] = [faces.x, faces.y, tip.z, at_tip.y]
	return out


## The least and greatest z at which the line through [param at] along z meets [param tris] within [constant WINDOW] of [param z].
static func _faces(tris: PackedVector3Array, at: Vector2, z: float) -> Vector2:
	var out := Vector2(INF, -INF)
	for i in range(0, tris.size(), 3):
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		if (a.x < at.x and b.x < at.x and c.x < at.x) or (a.x > at.x and b.x > at.x and c.x > at.x):
			continue
		var w := _weights(at, a, b, c)
		if w.x < 0.0 or w.y < 0.0 or w.z < 0.0:
			continue
		var hit := a.z * w.x + b.z * w.y + c.z * w.z
		if absf(hit - z) <= WINDOW:
			out = Vector2(minf(out.x, hit), maxf(out.y, hit))
	return out


static func _weights(at: Vector2, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var area := (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
	if absf(area) < 1e-12:
		return Vector3(-1.0, -1.0, -1.0)
	var v := ((at.x - a.x) * (c.y - a.y) - (c.x - a.x) * (at.y - a.y)) / area
	var w := ((b.x - a.x) * (at.y - a.y) - (at.x - a.x) * (b.y - a.y)) / area
	return Vector3(1.0 - v - w, v, w)


## The middle and ring fingertips lie on the grip's far face, not in it (their bones, [param sunk] metres under it at most: a gloved tip is 11 mm
## thick). Only where the mesh has a face there.
static func check(suite: Node, id: StringName, tris: PackedVector3Array, sunk := 0.004) -> void:
	var m := measure(suite._client, tris)
	var line := "centre %.3f" % m[&"centre"].z
	var deepest := -INF
	var widest := 0.0
	for finger in FINGERS:
		var f: Array = m[finger]
		line += "  %s near %.3f far %.3f tip %.3f far-at-tip %.3f" % [finger, f[0], f[1], f[2], f[3]]
		if finger != &"pinky" and is_finite(f[3]):
			deepest = maxf(deepest, f[3] - f[2])
		if finger != &"pinky" and is_finite(f[0]) and is_finite(f[1]):
			widest = maxf(widest, f[1] - f[0])
	print("  GRIPW %s %s" % [id, line])
	suite._check(deepest <= sunk, "%s hip: the firing fingertips lie on the grip's far face, not in it (%.3f m under it, at most %.3f)" % [id, deepest, sunk], line)
	var most := WIDEST_ROUND if id in ROUND else WIDEST
	suite._check(widest <= most, "%s hip: the drawn handle is no wider than a hand closes round (%.3f m, at most %.3f)" % [id, widest, most], line)

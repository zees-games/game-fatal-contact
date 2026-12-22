extends RefCounted
## The firing hand closed on the handle it holds: the palm stood off by the handle's own half width and each finger bent to come round its front and
## lie on its far face. One pose fitted every gun before, so on a wide grip the palm and the fingertips sank into it and only pale ovals showed.
## Levers are static; the width is fc-weapons' own measure of the mesh (level 74), so a new gun needs no row here.

## The bare kinds a handle is held in, each with its fitted twin's name.
const FITTED: Dictionary[StringName, StringName] = {
	&"rifle": &"rifle@fit", &"rifle_grip": &"rifle_grip@fit", &"shotgun": &"shotgun@fit", &"launcher": &"launcher@fit",
	&"launcher_tube": &"launcher_tube@fit", &"foregrip_rifle": &"foregrip_rifle@fit",
	&"pistol": &"pistol@fit", &"foregrip_sidearm": &"foregrip_sidearm@fit", &"sniper": &"sniper@fit",
}
## The hand's segment lengths past each knuckle (GSViewHand.SEGMENTS), metres.
const SEGMENTS: Dictionary[StringName, Vector2] = {&"middle": Vector2(0.046, 0.029), &"ring": Vector2(0.043, 0.027), &"pinky": Vector2(0.034, 0.021)}
const INDEX := Vector3(0.042, 0.025, 0.021)

## Fits the hand at all (0 keeps the kinds' own poses).
static var amount := 1.0
## The palm's surface in front of the wrist's plane, and half a gloved finger's thickness, metres.
static var palm := 0.014
static var finger := 0.011
## The half widths fitted, metres in the hand's size.
static var narrowest := 0.008
static var widest := 0.026
## A handle wider than this half width sits nearer the fingers, by [member wide_deeper] metres for each metre over it: a finger just long enough to
## cross a wide handle's front does not come back behind it, so held in the palm's middle the handle was outside the middle finger's loop.
static var wide_from := 0.018
static var wide_deeper := 1.0
## The knuckle's bend tried first and last, and the most the second joint folds, degrees. The knuckle bends as far as it can, so the finger lies
## against the handle's front: with the second joint favoured the long middle finger ran 3 cm ahead of a narrow grip before it folded back.
static var first_most := 80.0
static var first_least := 30.0
static var second_most := 112.0


## The kind [param rig] closes into for a handle [param radius] metres (world) in half width held in [param kind]: its fitted twin, kept up to date.
static func fit(rig: GSPlayerViewArms, kind: StringName, radius: float) -> StringName:
	if amount <= 0.0 or rig == null or radius <= 0.0 or not FITTED.has(kind) or not rig.hand_poses.has(kind):
		return kind
	var size := rig.hand_life_size() * rig.global_basis.y.length()
	if size <= 0.0:
		return kind
	size *= float(((rig.hand_poses[kind] as Dictionary)[&"firing"] as Dictionary).get(&"size", 1.0))
	var half := clampf(radius / size, narrowest, widest)
	var twin := FITTED[kind]
	if not rig.hand_poses.has(twin):
		var own: Dictionary = (rig.hand_poses[kind] as Dictionary).duplicate()
		own[&"firing"] = (own[&"firing"] as Dictionary).duplicate()
		rig.hand_poses[twin] = own
	var firing: Dictionary = rig.hand_poses[twin][&"firing"]
	if absf(float(firing.get(&"half", -1.0)) - half) < 0.0003:
		return twin
	firing[&"half"] = half
	var centre: Vector3 = firing.get(&"centre", Vector3(0.0, 0.066, 0.026))
	centre.z = palm + half
	var own_centre: Vector3 = ((rig.hand_poses[kind] as Dictionary)[&"firing"] as Dictionary).get(&"centre", Vector3(0.0, 0.066, 0.026))
	centre.y = own_centre.y + maxf(0.0, half - wide_from) * wide_deeper
	firing[&"centre"] = centre
	for digit: StringName in SEGMENTS:
		firing[digit] = curl(SEGMENTS[digit], centre.z + half + finger)
	var own_index: Vector3 = ((rig.hand_poses[kind] as Dictionary)[&"firing"] as Dictionary).get(&"index", Vector3(22.0, 48.0, 18.0))
	firing[&"index"] = trigger(own_index, centre.z)
	return twin


## The trigger finger's bends: [param curls] opened until its tip stops [param out] metres in front of its knuckle, on the gun's centre line where
## the trigger is. Bent as authored it crossed the whole gun and stuck out of its far side under the guard, a loose straight finger.
static func trigger(curls: Vector3, out: float) -> Vector3:
	var part := 1.0
	while part > 0.2:
		var c := curls * part
		if INDEX.x * sin(deg_to_rad(c.x)) + INDEX.y * sin(deg_to_rad(c.x + c.y)) + INDEX.z * sin(deg_to_rad(c.x + c.y + c.z)) <= out:
			return c
		part -= 0.05
	return curls * part


## The three joint bends (degrees) that put a finger of [param lengths] over a face [param out] metres in front of its knuckle.
static func curl(lengths: Vector2, out: float) -> Vector3:
	var first := first_most
	while first >= first_least:
		var across := (out - lengths.x * sin(deg_to_rad(first))) / lengths.y
		var bend := 180.0 - rad_to_deg(asin(clampf(across, -1.0, 1.0)))
		if absf(across) <= 0.97 and bend - first <= second_most:
			return Vector3(first, bend - first, clampf(185.0 - bend, 4.0, 70.0))
		first -= 2.0
	# Too short to come round (a little finger on a wide grip): straight across the handle's front, its last joint folded over the far edge.
	return Vector3(80.0, 10.0, 70.0)


## The kind [param kind] was fitted from.
static func bare(kind: StringName) -> StringName:
	var found: Variant = FITTED.find_key(kind)
	return found if found != null else kind

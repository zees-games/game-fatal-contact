extends GSFpsHullBody


static func hull_at(feet: Vector3, height: float, radius: float) -> AABB:
	return AABB(feet - Vector3(radius, 0.0, radius), Vector3(radius * 2.0, height, radius * 2.0))


## Gap left between a mover and a hull set back by [method hull_against]: under the motor's skin, far over float rounding at a map's edge.
const SET_BACK_GAP := 5e-4
## An overlap this shallow at a hull's top is a mover standing on it, not one inside it.
const TOP_OVERLAP := 0.05


## [method hull_at] for a lag-compensated mover standing at [param me], its face set back to the mover's where the two overlap by up to a radius.
## The mover sees others at wire positions (steps of about 8 mm) and in the past, so a player it already touches can step into it. A sweep that starts inside a box is a miss
## ([method GSFpsFlatBody._slab_sweep]), and the mover then walked straight through. Set back, the hull stops it going deeper and leaves it free to move off or along.
## A deeper overlap is left alone: players spawned in one place still walk apart.
static func hull_against(feet: Vector3, height: float, radius: float, me: Vector3) -> AABB:
	var box := hull_at(feet, height, radius)
	var up := me.y - feet.y
	if up >= height or up <= -height * 0.7:
		return box
	var dx := me.x - feet.x
	var dz := me.z - feet.z
	var in_x := radius * 2.0 - absf(dx)
	var in_z := radius * 2.0 - absf(dz)
	var depth := minf(in_x, in_z)
	if depth <= -SET_BACK_GAP or depth > radius:
		return box
	if height - up < TOP_OVERLAP:
		box.size.y = up - SET_BACK_GAP
		return box
	var cut := depth + SET_BACK_GAP
	if in_x <= in_z:
		box.size.x -= cut
		if dx < 0.0:
			box.position.x += cut
	else:
		box.size.z -= cut
		if dz < 0.0:
			box.position.z += cut
	return box

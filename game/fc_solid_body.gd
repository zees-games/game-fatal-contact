extends GSFpsHullBody

const FcPlayerTunables := preload("fc_player_tunables.gd")


static func hull_at(feet: Vector3, height: float, radius: float) -> AABB:
	return AABB(feet - Vector3(radius, 0.0, radius), Vector3(radius * 2.0, height, radius * 2.0))


## Hull height of [param ctl]'s avatar: standing, crouched or between.
static func height_of(ctl) -> float:
	return lerpf(ctl.tunables.stand_height, ctl.tunables.crouch_height, ctl.state.crouch_fraction)


## Whether one of [param hulls] rests over a mover at [param feet], [param height] tall, inside the room it needs to grow
## to [param stand].
static func rests_on(hulls: Array, feet: Vector3, height: float, stand: float, radius: float) -> bool:  # perf-lint: allow untyped_array the hull list the controller takes
	var room := AABB(feet + Vector3(-radius, height - TOP_OVERLAP, -radius), Vector3(radius * 2.0, stand - height + TOP_OVERLAP, radius * 2.0))
	for box: AABB in hulls:
		if box.position.y >= room.position.y and room.intersects(box):
			return true
	return false


## [param ctl]'s apply_command, holding the crouch while a blocking player rests on top: the motor's stand-up test sees
## the map only, and a hull grown into the one above drops it through. The same on the server and the predicting client;
## the caller's command is left as it was.
# hot-script: only a crouched, grounded player not holding crouch reads its hulls; everyone else is three compares
static func apply_movement(ctl, command: GSFpsCommand, hulls_fn: Callable, id: int, tick: int) -> void:
	ctl.apply_command(command)
	var s: GSFpsState = ctl.state
	if s.crouch_fraction <= 0.0 or s.mode != GSFpsState.Mode.GROUND or not hulls_fn.is_valid():
		return
	if command.is_pressed(GSFpsCommand.BUTTON_CROUCH):
		return
	var hulls: Array = hulls_fn.call(id, tick)  # perf-lint: allow all the injected hull source, crouched players only
	if rests_on(hulls, s.position, height_of(ctl), ctl.tunables.stand_height, ctl.tunables.radius):
		var held := command.duplicate_command()
		held.set_button(GSFpsCommand.BUTTON_CROUCH, true)
		ctl.current_command = held


## Whether one of [param hulls] rests over a mover at [param feet], [param height] tall, inside the room it needs to grow
## to [param stand].
static func rests_on(hulls: Array, feet: Vector3, height: float, stand: float, radius: float) -> bool:  # perf-lint: allow untyped_array the hull list the controller takes
	var room := AABB(feet + Vector3(-radius, height - TOP_OVERLAP, -radius), Vector3(radius * 2.0, stand - height + TOP_OVERLAP, radius * 2.0))
	for box: AABB in hulls:
		if box.position.y >= room.position.y and room.intersects(box):
			return true
	return false


## Half extents of the native head query. A head is anywhere from crouch to standing height, so it asks about the middle
## and adds half the difference to [param tolerance].
static func head_query(tolerance: float) -> Vector3:
	var half := (FcPlayerTunables.stand_height_m() - FcPlayerTunables.crouch_height_m()) * 0.5
	return Vector3(FcPlayerTunables.radius_m(), FcPlayerTunables.stand_height_m() - half, tolerance + half)


## Gap left between a mover and a hull set back by [method hull_against]: under the motor's skin, far over float rounding at a map's edge.
const SET_BACK_GAP := 5e-4
## An overlap this shallow at a hull's top is a mover standing on it, not one inside it.
const TOP_OVERLAP := 0.05


## [method hull_at] for a lag-compensated mover at [param me]: a face it overlaps by up to a radius is set back to the mover's,
## since a sweep starting inside a box misses ([method GSFpsFlatBody._slab_sweep]) and it walked through. Wire positions and lag let
## a touching player step in. Deeper overlaps are left alone: players spawned in one place still walk apart.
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

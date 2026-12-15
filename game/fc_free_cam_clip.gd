extends RefCounted

## Keeps the spectator's free camera inside the level. [b]The free camera used to fly through walls[/b]: gs-spectate's
## `GSSpectatorFreeCam.step` is pure arithmetic (it reads no level), so a dead player roaming a map ended up in the
## brushes and looked at the inside of a wall (owner native footage 2026-12-14, "free camera in wall").
## The sweep is a sphere per axis in turn, so a camera flying into a wall slides along it instead of stopping dead.

## The camera's size. A little over the near plane's reach, so the wall never cuts the picture.
const RADIUS := 0.3


## Where a camera that flew from [param from] to [param to] ends up. [param space] null (no physics world yet)
## leaves [param to] alone, as does a [param from] that is itself clear and a [param to] with nothing between.
static func clip(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, mask: int) -> Vector3:
	if space == null:
		return to
	var at := from
	for axis in 3:
		var step := to[axis] - from[axis]
		if absf(step) < 0.00001:
			continue
		var end := at
		end[axis] += step
		var clear := GSCameraProbe.clear_length(space, at, end, RADIUS, mask)
		at[axis] += signf(step) * clear
	return at

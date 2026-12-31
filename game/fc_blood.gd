extends GSFxBlood
## Blood on the surface behind a body the local player hit, from the HIT event the server already sends.


## The server confirmed a hit on [param victim] at [param point], seen from [param from]. Null for a victim that is not a body.
func on_body_hit(victim: int, point: Vector3, from: Vector3, reach: float = 4.0) -> Node3D:
	return GSSimFxBloodPool.body_splat(self, victim, point, from, reach, 0.8)



extends GSFpsHullBody

## Hull height of [param ctl]'s avatar: standing, crouched or between.
static func height_of(ctl) -> float:
	return lerpf(ctl.tunables.stand_height, ctl.tunables.crouch_height, ctl.state.crouch_fraction)

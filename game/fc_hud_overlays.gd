@tool
extends "fc_hud_labels.gd"

## The HUD's full-screen overlays: sizing one to the whole viewport, and the red hurt edge.


## Frames the hurt overlay is drawn faintly under the cover; its shader compiled on the first hit otherwise.
const HURT_WARM_FRAMES := 3
var _hurt_warm_frames := 0


## Draws the hurt overlay faintly for a few frames (the prewarm calls this under the loading cover).
func warm_hurt() -> void:
	_hurt_warm_frames = HURT_WARM_FRAMES


## The rim from low health never goes deeper than this, and eases to [constant HURT_LOW_SETTLED] of it after [constant HURT_LOW_EASE_SEC] seconds
## of staying hurt: footage showed a player at 2 HP with the screen edge red for 28 s, which hid the map they were fighting on.
const HURT_LOW_MAX := 0.55
const HURT_LOW_SETTLED := 0.55
const HURT_LOW_EASE_SEC := 5.0
var _low_since_msec := -1


## Blood for the followed player's wounds, and over your own dead eyes; none otherwise while dead, with gore off or before the server's rules are known.
var _blood_player: Object = null
var _blood_msec := 0
var _blood_was_dead := false

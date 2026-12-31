extends RefCounted
## Repairs the first-person glove's skin at the finger roots. The addon's glove ([GSViewHand]) gives each vertex to one finger or to the palm
## with nothing between, and its ring and pinky are one surface at the tips, so a closed grip tears the knuckles and strings a web between them.
## This cuts the web, eases the roots' weights and rounds the finger's own joints.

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
	GSSimFcArms.repair_skin(arrays, skeleton)

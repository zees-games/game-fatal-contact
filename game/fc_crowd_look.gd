extends RefCounted

## One gs-sim call over every player's own objects ([code]GSSimCrowdLook[/code]) for what a client asks of all of them
## again and again: whose health fell, and whose figure is drawn.

const FcSideLoops := preload("fc_side_loops.gd")
const CLASS := &"GSSimCrowdLook"
## The values a drop takes.
const STRIDE := 4


## A new watch, or null (said once) without the library.
static func make() -> Object:
	return FcSideLoops.make_native(CLASS, &"figures")

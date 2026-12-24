extends RefCounted

## Where the kill feedback and the reload prompt go while a scope is up: off the lens and off the aim point. The footage of
## 12-23 had "Reload" printed on the glass and the medals and "+175 Bot 3" across the sight picture.

## The scope and its housing on screen, as a radius in shares of the frame's shorter side.
const REACH := 0.32
const GAP := 12.0
## What the medal row needs above and below its centre: the badge, and the name under it.
const MEDAL_ABOVE := 34.0
const MEDAL_BELOW := 64.0
## A "+points  Victim" line's left edge from the middle, and the prompt's top, with no scope up.
const POPUP_LEFT := 64.0
const PROMPT := Rect2(-330.0, 120.0, 300.0, 36.0)


static func reach(frame: Vector2) -> float:
	return minf(frame.x, frame.y) * REACH


static func popup_left(frame: Vector2, scoped: bool) -> float:
	return reach(frame) + GAP if scoped else POPUP_LEFT


## The medal row's centre height: under the lens, never past the bottom edge.
static func medal_y(frame: Vector2, scoped: bool) -> float:
	if not scoped:
		return frame.y * 0.27
	return minf(frame.y * 0.5 + reach(frame) + GAP + MEDAL_ABOVE, frame.y - MEDAL_BELOW)


## The prompt's box from the frame's middle: left of the lens, or under the medals where the frame is too narrow for that.
static func prompt_box(frame: Vector2, scoped: bool) -> Rect2:
	if not scoped:
		return PROMPT
	var left := -reach(frame) - GAP - PROMPT.size.x
	if left >= -frame.x * 0.5:
		return Rect2(Vector2(left, -PROMPT.size.y * 0.5), PROMPT.size)
	var under := medal_y(frame, true) - frame.y * 0.5 + MEDAL_BELOW + GAP
	return Rect2(Vector2(-PROMPT.size.x * 0.5, under), PROMPT.size)

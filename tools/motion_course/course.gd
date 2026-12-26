extends RefCounted
## The motion course's script: what every driven bot does on every tick. INTERFACE (lane A owns the body).
## Bump VERSION on any change to what a bot does; a run is compared only with a run of the same VERSION.

const VERSION := 0
const TICK_RATE := 60

## Named stretches of the course in order: [{"name": String, "start": int tick, "ticks": int}].
static func segments() -> Array[Dictionary]:
	return []

## The course's length in ticks.
static func length() -> int:
	var total := 0
	for s in segments():
		total = maxi(total, int(s.start) + int(s.ticks))
	return total

## What bot [param bot] does at course tick [param tick]:
## {"move": Vector2 (x right, y forward, -1..1), "yaw": float radians, "pitch": float radians,
##  "actions": PackedStringArray of held "fire", "reload", "aim", "jump", "crouch", "walk", "sprint", "melee",
##  "weapon": StringName to hold ("" keeps it)}.
static func command(_bot: int, _tick: int) -> Dictionary:
	return {"move": Vector2.ZERO, "yaw": 0.0, "pitch": 0.0, "actions": PackedStringArray(), "weapon": &""}

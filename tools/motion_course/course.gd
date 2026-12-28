extends RefCounted
## The motion course's script: what every driven bot does on every tick. INTERFACE (lane A owns the body).
## Bump VERSION on any change to what a bot does; a run is compared only with a run of the same VERSION.
##
## Ticks are course ticks at TICK_RATE, whatever the server's tick rate is (driver.gd converts). Between segments
## there is a GAP of settle ticks, at whose start every bot is put on the next segment's spot.

const FcBindings := preload("../../game/fc_bindings.gd")

const VERSION := 2
const TICK_RATE := 60
## The built-in map the spots below are on.
const MAP := &"dm_box"
## Settle ticks before each segment (no segment covers them).
const GAP := 60
## The input action a playing client presses for each of a command's actions (live.gd).
const BOUND: Dictionary = {"jump": &"gs_fps_jump", "crouch": FcBindings.DUCK, "walk": FcBindings.WALK,
	"sprint": FcBindings.DASH, "fire": FcBindings.FIRE, "aim": FcBindings.AIM, "reload": FcBindings.RELOAD,
	"melee": FcBindings.BASH}

## Where a segment starts: "at" is bot 0's feet, "yaw" the heading (radians, Godot's Y rotation: -PI/2 faces +X),
## "step" the offset from one bot to the next. "flat" is the open south strip; the stairs are the north-west corner
## stair (ten 0.36 treads up to a landing at 3.6), too narrow for bots abreast, so they go single file.
## "wall_left" and "wall_right" run along the outer wall on that hand, single file so that every bot is beside it.
const SPOTS := {
	&"flat": {"at": Vector3(-10.0, 0.0, 14.5), "yaw": -PI * 0.5, "step": Vector3(0.0, 0.0, 1.6)},
	&"stairs_foot": {"at": Vector3(-6.0, 0.0, -22.5), "yaw": PI * 0.5, "step": Vector3(1.5, 0.0, 0.0)},
	&"stairs_top": {"at": Vector3(-18.0, 3.65, -22.5), "yaw": -PI * 0.5, "step": Vector3(-1.5, 0.0, 0.0)},
	&"wall_left": {"at": Vector3(-2.0, 0.0, -23.5), "yaw": -PI * 0.5, "step": Vector3(-1.5, 0.0, 0.0)},
	&"wall_right": {"at": Vector3(-6.0, 0.0, 23.5), "yaw": -PI * 0.5, "step": Vector3(-1.5, 0.0, 0.0)},
}

## [name, length in ticks, spot]. Order is the course's order; death is last because it takes the bots out.
const PLAN := [
	[&"idle", 120, &"flat"],
	[&"walk", 120, &"flat"],
	[&"run", 120, &"flat"],
	[&"sprint", 120, &"flat"],
	[&"back", 90, &"flat"],
	[&"strafe", 192, &"flat"],
	[&"stop", 120, &"flat"],
	[&"turn_90", 150, &"flat"],
	[&"turn_180", 150, &"flat"],
	[&"run_turn_90", 120, &"flat"],
	[&"run_turn_180", 132, &"flat"],
	[&"crouch", 180, &"flat"],
	[&"jump", 120, &"flat"],
	[&"run_jump", 150, &"flat"],
	[&"stairs_up", 180, &"stairs_foot"],
	[&"stairs_down", 180, &"stairs_top"],
	[&"slide", 150, &"flat"],
	[&"wall_run_left", 150, &"wall_left"],
	[&"wall_run_right", 150, &"wall_right"],
	[&"wall_jump", 150, &"wall_left"],
	[&"hit", 150, &"flat"],
	[&"death", 240, &"flat"],
]

## How long a "fast" turn takes, standing and running.
const TURN_TICKS := 6
const RUN_TURN_TICKS := 15
const JUMP_HOLD := 6
## A wall run is entered with a jump at a sprint, this far turned into the wall (radians); a second jump springs off it.
const WALL_JUMP_ON := 36
const WALL_JUMP_OFF := 66
const WALL_LEAN_IN := 0.12


## Named stretches of the course in order: [{"name": String, "start": int tick, "ticks": int, "spot": StringName}].
static func segments() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := 0
	for row: Array in PLAN:
		at += GAP
		out.append({"name": String(row[0]), "start": at, "ticks": int(row[1]), "spot": row[2]})
		at += int(row[1])
	return out


## The course's length in ticks.
static func length() -> int:
	var total := 0
	for s in segments():
		total = maxi(total, int(s.start) + int(s.ticks))
	return total


## The segment [param tick] belongs to, its settle gap included ({} past the end). The tick is in the gap when it is
## below the segment's "start".
static func segment_at(tick: int) -> Dictionary:
	for s in segments():
		if tick < int(s.start) + int(s.ticks):
			return s
	return {}


## What bot [param bot] does at course tick [param tick]:
## {"move": Vector2 (x right, y forward, -1..1), "yaw": float radians relative to the segment spot's heading
##  (positive turns left), "pitch": float radians (positive looks up),
##  "actions": PackedStringArray of held "fire", "reload", "aim", "jump", "crouch", "walk", "sprint", "melee",
##  "weapon": StringName to hold ("" keeps it),
##  "event": &"" or, on the one tick the server does it to the bot, &"hit" or &"die"}.
## Every bot does the same.
static func command(_bot: int, tick: int) -> Dictionary:
	var move := Vector2.ZERO
	var yaw := 0.0
	var actions := PackedStringArray()
	var event := &""
	var segment := segment_at(tick)
	var t := tick - int(segment.get("start", 0))
	if not segment.is_empty() and t >= 0:
		match String(segment.name):
			"walk":
				move = Vector2(0.0, 1.0)
				actions.append("walk")
			"run":
				move = Vector2(0.0, 1.0)
			"sprint":
				move = Vector2(0.0, 1.0)
				actions.append("sprint")
			"back":
				move = Vector2(0.0, -1.0)
			"strafe":
				move = Vector2(1.0 if (t / 48) % 2 == 0 else -1.0, 0.0)
			"stop":
				move = Vector2(0.0, 1.0 if t < 60 else 0.0)
			"turn_90":
				yaw = _there_and_back(t, PI * 0.5)
			"turn_180":
				yaw = _there_and_back(t, PI)
			"run_turn_90":
				move = Vector2(0.0, 1.0)
				yaw = -PI * 0.5 * _ramp(t, 72, RUN_TURN_TICKS)
			"run_turn_180":
				move = Vector2(0.0, 1.0)
				yaw = -PI * _ramp(t, 72, RUN_TURN_TICKS)
			"crouch":
				if t >= 30 and t < 150:
					actions.append("crouch")
				if t >= 90 and t < 150:
					move = Vector2(0.0, 1.0)
			"jump":
				if t >= 30 and t < 30 + JUMP_HOLD:
					actions.append("jump")
			"run_jump":
				move = Vector2(0.0, 1.0 if t < 120 else 0.0)
				if t >= 84 and t < 84 + JUMP_HOLD:
					actions.append("jump")
			"stairs_up", "stairs_down":
				move = Vector2(0.0, 1.0 if t < 138 else 0.0)
			"slide":
				move = Vector2(0.0, 1.0 if t < 110 else 0.0)
				if t < 110:
					actions.append("sprint")
				if t >= 45 and t < 110:
					actions.append("crouch")
			"wall_run_left", "wall_run_right", "wall_jump":
				move = Vector2(0.0, 1.0 if t < 120 else 0.0)
				if t < 120:
					actions.append("sprint")
				if t < WALL_JUMP_OFF:
					yaw = -WALL_LEAN_IN if String(segment.name) == "wall_run_right" else WALL_LEAN_IN
				var off := String(segment.name) == "wall_jump" and t >= WALL_JUMP_OFF and t < WALL_JUMP_OFF + JUMP_HOLD
				if off or (t >= WALL_JUMP_ON and t < WALL_JUMP_ON + JUMP_HOLD):
					actions.append("jump")
			"hit":
				if t == 30 or t == 90:
					event = &"hit"
			"death":
				if t == 30:
					event = &"die"
	return {"move": move, "yaw": yaw, "pitch": 0.0, "actions": actions, "weapon": &"", "event": event}


## 0 before [param from], 1 after [param from] + [param over], linear between.
static func _ramp(t: int, from: int, over: int) -> float:
	return clampf(float(t - from) / float(over), 0.0, 1.0)


## Stands, turns [param angle] left at 0.5 s, holds, turns back at 1.5 s.
static func _there_and_back(t: int, angle: float) -> float:
	return angle * (_ramp(t, 30, TURN_TICKS) - _ramp(t, 90, TURN_TICKS))

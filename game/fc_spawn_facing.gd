extends RefCounted

const FcPlayer := preload("fc_player.gd")
## Turns a spawn that looks at a wall to look along the longest open line.
##
## A converted map can hand every spawn one yaw (dm-hot-cn-v1: 49 of 50 points at -90) or none (the surf maps: all 0), so a point in
## a corner starts its player staring at brick (nightly fc-ffa-gungame-spawn-audit-1; `headless_spawn_audit` counts it per map). A
## point whose own yaw has a clear line is left exactly as authored; only one that ends inside [constant NEAR] metres is turned,
## to the nearest of [constant STEPS] headings whose line runs farthest.

## A forward line at eye height that ends inside this many metres is a wall in the player's face.
const NEAR := 1.5
## How far a heading is followed; a line this long is as good as any.
const LOOK := 12.0
const STEPS := 16


## The yaw a spawn point at `at` starts with: its own, turned to the open when it faces a wall (a converted map carries one yaw for every point).
static func yaw_for(game: Node, at: Transform3D) -> float:
	return open_yaw(game.combat.trace if game.combat != null else null, at.origin, at.basis.get_euler().y, FcPlayer.eye_height())


## Yaw in radians, [param yaw] unless it faces a wall, then the heading with the most room (the one nearest [param yaw] among ties).
static func open_yaw(trace: GSTrace, origin: Vector3, yaw: float, eye_height: float) -> float:
	if trace == null:
		return yaw
	var eye := origin + Vector3(0.0, eye_height, 0.0)
	if _room(trace, eye, yaw) >= NEAR:
		return yaw
	var best := yaw
	var best_room := 0.0
	for k in STEPS:
		var heading := yaw + TAU * float(k) / float(STEPS)
		var room := _room(trace, eye, heading)
		if room > best_room + 0.01:
			best_room = room
			best = heading
	return wrapf(best, -PI, PI)


static func _room(trace: GSTrace, eye: Vector3, yaw: float) -> float:
	var hit := trace.ray(eye, Vector3(-sin(yaw), 0.0, -cos(yaw)), LOOK)
	return LOOK if not hit.ok() else hit.distance


## Whether no heading from `origin` has [constant NEAR] metres of room: a point in a slot, which turning cannot save.
static func cramped(trace: GSTrace, origin: Vector3, eye_height: float) -> bool:
	if trace == null:
		return false
	var eye := origin + Vector3(0.0, eye_height, 0.0)
	return _room(trace, eye, open_yaw(trace, origin, 0.0, eye_height)) < NEAR

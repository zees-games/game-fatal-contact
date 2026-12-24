extends RefCounted

## headless_killcam's check of the killcam's native skeleton poses (GSSimKillcamPoses) against FcKillcamBodies.pose_of
## and pose_unchanged, for the bodies of a live match, each of a figure's hold marks, and a figure of its own script.

const Bodies := preload("../game/fc_killcam_bodies.gd")
const Native := preload("../game/fc_killcam_native.gd")

const CHECKS := 4


class OwnFigure:
	extends GSHumanoidFigure


static func check(suite: GSGameCheckSuite, all: Array) -> void:
	if not Native.poses_available():
		for i in CHECKS:
			suite._check(true, "no native killcam poses in this install: the script reads every body")
		return
	var shown: Array = all.filter(func(p: Object) -> bool: return not Bodies.pose_of(p as Node).is_empty())
	var wrong: Array[String] = []
	var taken := _compare(all, wrong, "as drawn")
	for p: Object in shown:
		var f: GSHumanoidFigure = p.figure
		var was: Array = [f.hold, f.downed, f.clip, f._st_seen, f._st_far]
		f.hold = GSHumanoidFigure.Hold.GUN
		for i in 16:
			f.downed = i & 1 != 0
			f.clip = GSHumanoidClips.DEATH if i & 2 else &"idle"
			f._st_seen = i & 4 == 0
			f._st_far = 1000.0 if i & 8 else 1.0
			taken += _compare([p], wrong, "marks %d" % i)
		f.hold = was[0]
		f.downed = was[1]
		f.clip = was[2]
		f._st_seen = was[3]
		f._st_far = was[4]
	suite._check(shown.size() > 0 and taken == all.size() + 16 * shown.size() and wrong.is_empty(),
		"the killcam's native poses are the script's, to the bit", "%d shown, %d taken, %s" % [shown.size(), taken, wrong.slice(0, 4)])
	suite._check(_kept_as_script(shown, wrong) and wrong.is_empty(), "and it keeps the poses the script keeps", str(wrong.slice(0, 4)))
	var held := {}
	var one: Object = shown[0]
	var figure: Node3D = one.figure
	var own := OwnFigure.new()
	one.figure = own
	var left := Native.record_poses([one], [1], {}, held, {}, true)
	one.figure = figure
	own.free()
	suite._check(left == PackedInt32Array([0, 0]) and held.is_empty(), "a figure of another script is left to the script", str(left))
	Native.enabled = false
	left = Native.record_poses(shown, _ids(shown), {}, held, {}, true)
	Native.enabled = true
	suite._check(left.size() == shown.size() + 1 and held.is_empty(), "cl_killcam_native 0 leaves every pose to the script", str(left.size()))


static func _ids(players: Array) -> Array:
	return players.map(func(p: Object) -> Variant: return p.player_id)


## How many of [param players] the kernel took; a pose unlike the script's is told in [param wrong].
static func _compare(players: Array, wrong: Array[String], what: String) -> int:
	var ids := _ids(players)
	var held := {}
	var left := Native.record_poses(players, ids, {}, held, {}, true).slice(1)
	for i in players.size():
		var row := Bodies.pose_of(players[i] as Node)
		var got: PackedFloat32Array = held.get(ids[i], PackedFloat32Array())
		if not left.has(i) and got.to_byte_array() != row.to_byte_array():
			wrong.append("%s: %d floats, not %d, first %s, not %s" % [what, got.size(), row.size(), got.slice(0, 1), row.slice(0, 1)])
	return players.size() - left.size()


## Whether each body is kept or read as [code]pose_unchanged[/code] says, over animation steps, ages and cl_killcam_pose_lod.
static func _kept_as_script(shown: Array, wrong: Array[String]) -> bool:
	var stale := PackedFloat32Array([-7.0])
	var seen := {}
	var now := Engine.get_process_frames()
	for p: Object in shown:
		var key: int = p.get_instance_id()
		var f: GSHumanoidFigure = p.figure
		var step := f.anim_step
		var before: Variant = Bodies._pose_read_at.get(key)
		for lod: bool in [true, false]:
			Bodies.pose_lod = lod
			for every: int in [1, 4]:
				f.anim_step = every
				for age: int in [0, 1, 3, 4, -1]:
					Bodies._pose_read_at.erase(key)
					if age >= 0:
						Bodies._pose_read_at[key] = now - age
					var keeps := Bodies.pose_unchanged(p as Node)
					var held := {}
					var left := Bodies.read_poses([p], [1], {1: stale}, held)
					var noted: int = Bodies._pose_read_at.get(key, -1)
					if left != PackedInt32Array([1 if keeps else 0]) or (held.get(1) == stale) != keeps \
							or noted != (now - age if keeps else now):
						wrong.append("step %d age %d lod %s: %s, script keeps %s" % [every, age, lod, left, keeps])
					seen[keeps] = true
		Bodies.pose_lod = true
		f.anim_step = step
		if before == null:
			Bodies._pose_read_at.erase(key)
		else:
			Bodies._pose_read_at[key] = before
	return seen.size() == 2

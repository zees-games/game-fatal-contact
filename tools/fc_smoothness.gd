extends RefCounted

## FC's side of gs-game's non-smooth animation check (docs/anim-review.md, "Smoothness"): the clips that are quick on purpose and
## the row set for one clip's sampled bone rotations. Shared by tools/anim_smoothness.gd (weapons) and
## tools/anim_smoothness_avatars.gd (avatars, monsters). The checker itself is gs-game's, preloaded by path.

const SMOOTHNESS := preload("res://addons/gs_game/qa/gs_game_anim_smoothness.gd")
## A swing or a recoil kick moves fast by design: gs-game scales the degree limits by its smooth_fast_tolerance for these.
const FAST_CLIPS: PackedStringArray = ["fire", "melee", "bolt", "throw", "jump"]


## The smoothness rows ({check, pass, value, limit, note}) of [param poses] (one Array of Quaternion per frame, in
## [param names] order) for [param clip] (the name after any fp_/tp_ prefix). [param lead] is the staged pose drawn one frame
## before the first (the capture's lead_pose), so the step into frame 1 is judged against the motion that led into frame 0.
static func rows(poses: Array, names: PackedStringArray, fps: float, clip: String, lead: Array = []) -> Array[Dictionary]:
	var limits := {"fast": FAST_CLIPS.has(clip.trim_prefix("fp_").trim_prefix("tp_").trim_prefix("avatar_"))}
	return SMOOTHNESS.evaluate(poses, names, fps, limits, PackedStringArray(), lead)


## The names of [param skeleton]'s bones, in the order the poses hold them.
static func bone_names(skeleton: Skeleton3D) -> PackedStringArray:
	var out := PackedStringArray()
	if skeleton != null:
		for b in skeleton.get_bone_count():
			out.append(skeleton.get_bone_name(b))
	return out


## One frame's bone rotations of [param skeleton], plus [param extra] rotations (a gun's) after them.
static func pose_of(skeleton: Skeleton3D, extra: Array[Quaternion] = []) -> Array:
	var pose: Array = []
	if skeleton != null:
		for b in skeleton.get_bone_count():
			pose.append(skeleton.get_bone_pose_rotation(b))
	pose.append_array(extra)
	return pose


## Where a failing clip moves fast: for the [param most] bones that turn furthest in one frame, the bone's turn (degrees) every
## frame, so a pop reads as part of a sweep (an ease too quick) or as one frame alone (a cut).
static func trace(poses: Array, names: PackedStringArray, most := 3) -> Dictionary:
	var steps := {}
	var peak := {}
	for f in range(1, poses.size()):
		var a: Array = poses[f - 1]
		var b: Array = poses[f]
		for n in mini(mini(a.size(), b.size()), names.size()):
			var deg := rad_to_deg((a[n] as Quaternion).angle_to(b[n] as Quaternion))
			if not steps.has(n):
				steps[n] = []
				peak[n] = 0.0
			(steps[n] as Array).append(snappedf(deg, 0.1))
			peak[n] = maxf(peak[n], deg)
	var order: Array = peak.keys()
	order.sort_custom(func(x, y) -> bool: return peak[x] > peak[y])
	var out := {}
	for n in order.slice(0, most):
		out[names[n]] = steps[n]
	return out


## The failing rows as "check: note" strings.
static func failures(result_rows: Array[Dictionary]) -> PackedStringArray:
	var out := PackedStringArray()
	for r in result_rows:
		if not bool(r["pass"]):
			out.append("%s %s: %s" % [r["check"], r["value"], r["note"]])
	return out

extends RefCounted
## The animation review's verdict on one clip: the worst numbers over its frames and the reasons it fails
## (tools/anim_review.gd measures the frames, docs/anim-review.md explains the numbers). Reads the frames only.

## Failure limits (pop_m 0.06 per 30 fps frame is 1.8 m/s of a part: a quick draw, aim-out or mag grab moves a hand 1.2-1.5 m/s and sat on the old 0.04 limit; a real pop is 0.1-0.3 m in a frame). Distances in metres, angles in degrees; steps and frame counts are per frame at 30 fps and _limit scales them.
const LIMITS := {"detach_m": 0.06, "intersect_m": 0.03, "near_cut_m": 0.005, "pop_m": 0.06, "pop_deg": 25.0,
	"pop_ratio": 3.0, "kick_m": 0.09, "wrong_hand_frames": 2, "hidden_frames": 3, "tpose_frames": 1,
	"muzzle_behind_m": 0.10, "muzzle_ahead_m": 0.10, "muzzle_off_m": 0.03, "hold_far_m": 1.0,
	# Model checks (docs/anim-review.md, "Model checks"; footage review theme D): the off-hand's gap to the gun, the hip gun's
	# across-over-depth ratio and screen share, a part's gap to the rest of the gun, a second gun-sized mesh's share of the gun.
	"support_off_m": 0.30, "across_ratio": 1.5, "screen_share": 0.5, "float_gap_m": 0.02, "extra_len": 0.5}
## Per-frame steps (a velocity) shrink at a higher fps; a frame count (a duration) grows. A kick is one impulse at any fps.
const PER_STEP: PackedStringArray = ["pop_m", "pop_deg"]
const PER_COUNT: PackedStringArray = ["wrong_hand_frames", "hidden_frames"]
## Hand pose kinds with no barrel: a knife, fists or a grenade has no muzzle to judge in its fire clip.
const NO_MUZZLE: Array[StringName] = [&"knife", &"fists", &"grenade"]

## The run's frames per second, the clip's key ("fp_fire") and ModelChecks.model_facts per built weapon (instance id).
var fps := 30
var _clip_key := ""
var _model_facts := {}


func _init(run_fps: int, clip_key: String, model_facts: Dictionary) -> void:
	fps = run_fps
	_clip_key = clip_key
	_model_facts = model_facts


## A limit at the run's fps (see PER_STEP and PER_COUNT).
func _limit(key: String) -> float:
	var v := float(LIMITS[key])
	if key in PER_STEP:
		return v * 30.0 / float(fps)
	if key in PER_COUNT:
		return v * float(fps) / 30.0
	return v


## The clip's worst numbers and the reasons it fails, frame indexes included so a sheet can be read at the right cell.
func judge(frames: Array[Dictionary]) -> Dictionary:
	var fail: Array = []
	var worst := {"hand_error": 0.0, "intersect": 0.0, "near": -1.0, "cut": 0.0, "pop_m": 0.0, "pop_deg": 0.0, "hold_m": 0.0}
	var counts := {"wrong_hand": 0, "hidden": 0, "tpose": 0, "detached": 0}
	var first := {}
	for i in frames.size():
		var f := frames[i]
		var steady: bool = not f.get("switching", false)
		var scoped: bool = f.get("scoped", false)
		for k in ["hand_error", "intersect", "near", "cut"]:
			if k == "intersect" and (f.get("aim_moving", false) or scoped or not steady):
				continue
			# Down a scope the arms are not drawn (arms_hidden_by_scope): where they are, and whether the hand holds the grip, is not on screen.
			if scoped and k in ["hand_error", "near"]:
				continue
			if f.has(k) and float(f[k]) > float(worst[k]):
				worst[k] = float(f[k])
				first[k] = i
		# The settled hip gun's depth (down the sights the eye stands back the gun's own length behind the rear sight, which is how far a stock is long, not a lens fault): a viewmodel_fov lens that gave its size back as distance drew it 1.5 m out, small behind the arms.
		if steady and f.has("weapon") and float(f.get("deploy", 1.0)) >= 0.99 and float(f.get("aim", 0.0)) < 0.02 and -float(f["weapon"][2]) > float(worst["hold_m"]):
			worst["hold_m"] = -float(f["weapon"][2])
			first["hold_m"] = i
		if float(f.get("hand_error", 0.0)) > LIMITS["detach_m"] and not scoped:
			counts["detached"] += 1
		if float(f.get("hand_swap", 0.0)) > 0.04 and not scoped:
			counts["wrong_hand"] += 1
			first["wrong_hand"] = first.get("wrong_hand", i)
		# Mid aim-in the gun sweeps across the view and the arm passes through a sideways line for one frame, the hand moving
		# smoothly (no pop is flagged beside it): a pose on the way, not a T-pose held.
		if f.get("tpose", false) and not f.get("aim_moving", false):
			counts["tpose"] += 1
			first["tpose"] = first.get("tpose", i)
		if steady and f.get("model_visible", false) and not f.get("scoped", false) and not f.get("holding", false):
			counts["hidden"] += 1
			first["hidden"] = first.get("hidden", i)
	var pops := _pops(frames, _clip_key.ends_with("fire"))
	worst["pop_m"] = pops["m"]
	worst["pop_deg"] = pops["deg"]
	if worst["hand_error"] > LIMITS["detach_m"]:
		fail.append("hand off grip %.3f m (%d frames, worst #%d)" % [worst["hand_error"], counts["detached"], first["hand_error"]])
	# Down the sights and in the inspect the forearm lies along the fore-end and the box test is against the gun's coarse bounds
	# (sight and stock overhang): up to 6 cm of overlap looks like a hand under the gun in the sheets (smg, lmg, revolver, battle rifle).
	var box_slack: float = 0.06 if _clip_key.ends_with("ads") or _clip_key.ends_with("inspect") else float(LIMITS["intersect_m"])
	if worst["intersect"] > box_slack:
		fail.append("forearm inside weapon %.3f m at #%d" % [worst["intersect"], first["intersect"]])
	# The test is the arm centre line plus its full radius: under 1 cm into the plane clips a sliver of skin at the screen edge.
	if worst["near"] > 0.01:
		fail.append("arm through near plane %.3f m at #%d" % [worst["near"], first["near"]])
	if worst["hold_m"] > LIMITS["hold_far_m"]:
		fail.append("gun held %.2f m out at #%d (small on screen)" % [worst["hold_m"], first["hold_m"]])
	if worst["cut"] > LIMITS["near_cut_m"]:
		fail.append("weapon through near plane %.3f m at #%d" % [worst["cut"], first["cut"]])
	if counts["wrong_hand"] > _limit("wrong_hand_frames"):
		fail.append("left hand nearer the grip in %d frames from #%d" % [counts["wrong_hand"], first["wrong_hand"]])
	if counts["tpose"] >= LIMITS["tpose_frames"]:
		fail.append("arms in T-pose in %d frames from #%d" % [counts["tpose"], first["tpose"]])
	if counts["hidden"] > _limit("hidden_frames"):
		fail.append("weapon drawn without arms in %d frames from #%d" % [counts["hidden"], first["hidden"]])
	for p: String in pops["at"]:
		fail.append(p)
	if _clip_key.ends_with("fire") and not _no_muzzle(frames):
		_judge_muzzle(frames, worst, fail)
	# A draw or holster whose deploy never leaves 1 is an instant swap: the gun appears or vanishes with no motion.
	if _clip_key.ends_with("draw") or _clip_key.ends_with("holster"):
		var low := 1.0
		for f in frames:
			low = minf(low, float(f.get("deploy", 1.0)))
		worst["deploy_min"] = low
		if low > 0.9:
			fail.append("no %s motion: deploy never below %.2f" % [_clip_key.trim_prefix("fp_"), low])
	_judge_model(frames, worst, fail)
	for k in worst:
		worst[k] = snappedf(float(worst[k]), 0.001)
	return {"worst": worst, "counts": counts, "fail": fail}


## The weapon model's own faults (docs/anim-review.md, "Model checks"; MASTER.md theme D), only measured here: an off-hand
## target off the gun, a hip gun turned sideways or standing up, one that fills the view, and in the idle and fire clips the
## model facts (flat colour, a placeholder primitive, a floating part, a second gun-sized mesh beside the held one).
func _judge_model(frames: Array[Dictionary], worst: Dictionary, fail: Array) -> void:
	var counts := {"support_off": 0, "across": 0, "screen": 0}
	var first := {}
	worst["support_off"] = 0.0
	worst["across"] = 0.0
	worst["screen"] = 0.0
	var no_muzzle := _no_muzzle(frames)
	var weapon_id := 0
	for i in frames.size():
		var f := frames[i]
		weapon_id = int(f.get("weapon_id", weapon_id))
		if f.get("switching", false) or f.get("reloading", false) or f.get("scoped", false) or not f.get("holding", false):
			continue
		var off := float(f.get("support_off", 0.0))
		if off > float(worst["support_off"]):
			worst["support_off"] = off
			first["support_off"] = i
		if off > LIMITS["support_off_m"]:
			counts["support_off"] += 1
		var hip: bool = float(f.get("deploy", 1.0)) >= 0.99 and float(f.get("aim", 0.0)) < 0.02
		if not hip or not (_clip_key.ends_with("idle") or _clip_key.ends_with("fire")):
			continue
		for k in ["across", "screen"]:
			if k == "across" and no_muzzle:
				continue
			var v := float(f.get(k, 0.0))
			if v > float(worst[k]):
				worst[k] = v
				first[k] = i
		if not no_muzzle and float(f.get("across", 0.0)) > LIMITS["across_ratio"]:
			counts["across"] += 1
		if float(f.get("screen", 0.0)) > LIMITS["screen_share"]:
			counts["screen"] += 1
	# Reported, not failed. Measured on all 197 weapon clips: median 0.125 m, p90 0.27, max 0.35, a continuum, so the
	# old 0.03 flagged every weapon (the support point is the palm target, off the surface) and one-handed pistols read as high as rifles.
	# 0.30 m sits above p90 and marks the worst clips; it becomes a failure once pistols are excluded (Nightly fc-test-scenes-all-1).
	if counts["support_off"] > _limit("hidden_frames"):
		worst["support_off_frames"] = counts["support_off"]
	if counts["across"] > _limit("hidden_frames"):
		fail.append("weapon turned sideways/vertical: across %.2f x its depth at #%d" % [worst["across"], first["across"]])
	if counts["screen"] > _limit("hidden_frames"):
		fail.append("weapon fills %d%% of the view at #%d" % [roundi(float(worst["screen"]) * 100.0), first["screen"]])
	if not (_clip_key.ends_with("idle") or _clip_key.ends_with("fire")) or not _model_facts.has(weapon_id):
		return
	var facts: Dictionary = _model_facts[weapon_id]
	worst["float_gap"] = facts["float_gap"]
	worst["extra_len"] = facts["extra_len"]
	if facts["flat"]:
		fail.append("flat untextured model")
	if facts["primitive"] != "":
		fail.append("placeholder primitive mesh %s" % facts["primitive"])
	if float(facts["float_gap"]) > LIMITS["float_gap_m"]:
		fail.append("part floats %.3f m off the gun: %s" % [facts["float_gap"], facts["float_part"]])
	if float(facts["extra_len"]) > LIMITS["extra_len"]:
		fail.append("second weapon-sized mesh %s (%.2f of the gun)" % [facts["extra_part"], facts["extra_len"]])


## Whether the clip's weapon is held in a barrel-less hand pose (NO_MUZZLE): its "muzzle" is only where a swing starts.
func _no_muzzle(frames: Array[Dictionary]) -> bool:
	for f in frames:
		if f.has("kind"):
			return StringName(f["kind"]) in NO_MUZZLE
	return false


## The muzzle against the gun in settled frames (deploy done, no swap): the flash must leave the barrel's end, not the
## receiver, the air in front or a point beside the gun.
func _judge_muzzle(frames: Array[Dictionary], worst: Dictionary, fail: Array) -> void:
	var ahead := -INF
	var behind := -INF
	var off := 0.0
	var at := {}
	for i in frames.size():
		var f := frames[i]
		if not f.has("muzzle_ahead") or f.get("switching", false) or float(f.get("deploy", 1.0)) < 0.99:
			continue
		var a := float(f["muzzle_ahead"])
		if a > ahead:
			ahead = a
			at["ahead"] = i
		if -a > behind:
			behind = -a
			at["behind"] = i
		if float(f["muzzle_off"]) > off:
			off = float(f["muzzle_off"])
			at["off"] = i
	if at.is_empty():
		return
	worst["muzzle_ahead"] = ahead
	worst["muzzle_behind"] = behind
	worst["muzzle_off"] = off
	if ahead > LIMITS["muzzle_ahead_m"]:
		fail.append("muzzle %.3f m in front of the barrel at #%d" % [ahead, at["ahead"]])
	if behind > LIMITS["muzzle_behind_m"]:
		fail.append("muzzle %.3f m inside the gun at #%d" % [behind, at["behind"]])
	if off > LIMITS["muzzle_off_m"]:
		fail.append("muzzle %.3f m beside the gun at #%d" % [off, at["off"]])


## Single-frame jumps of a hand, an elbow or the weapon, in camera space: far above both neighbours, so steady motion is not one.
## The weapon's own node changing (a swap) is not a pop, nor the hands' regrip in the frame after it, nor a hand jump off screen.
func _pops(frames: Array[Dictionary], firing := false) -> Dictionary:
	var out := {"m": 0.0, "deg": 0.0, "at": []}
	var keys := ["weapon", "Middle1.R", "Middle1.L", "LowerArm.R", "LowerArm.L"]
	for key in keys:
		var steps: Array[float] = []
		for i in range(1, frames.size()):
			# The elbows keep easing onto the new grip for a few frames (the pole turn ramps 4 degrees a frame), 3 of them past the regrip.
			# The arms take the new grip a frame after the weapon node swaps, low in the view: that frame is the swap too.
			var regrip: bool = key != "weapon" and i >= 2 and frames[i - 2].get("weapon_id") != frames[i - 1].get("weapon_id")
			if key.begins_with("LowerArm"):
				for back in range(3, 6):
					regrip = regrip or (i >= back and frames[i - back].get("weapon_id") != frames[i - back + 1].get("weapon_id"))
			# A free hand dropping out of view to its rest is a jump nobody sees.
			var side: String = key.right(2)
			var unseen: bool = key != "weapon" and not (frames[i - 1].get("seen" + side, true) or frames[i].get("seen" + side, true))
			# An elbow leaving the view (the aim pulling the arm across and out of the frame) is seen for half its step at most.
			if key.begins_with("LowerArm") and not (frames[i - 1].get("seen" + side, true) and frames[i].get("seen" + side, true)):
				unseen = true
			# The swap's first frame: the lowering starts at full speed (the gun drops 11 cm in it, by design) and the hands that hold it
			# follow by 2 cm out of a still frame. The weapon's own step stays judged.
			var onset: bool = key != "weapon" and frames[i].get("switching", false) and not frames[i - 1].get("switching", false)
			steps.append(-1.0 if regrip or unseen or onset else _step(frames[i - 1], frames[i], key))
		# Every shot kicks the gun and the hands on it back in one frame by design; the fire clip allows a kick, not a snap.
		_spikes(steps, _limit("kick_m") if firing else _limit("pop_m"), "%s jumps %.3f m at #%d", key, out, "m")
	var turns: Array[float] = []
	for i in range(1, frames.size()):
		var a: Dictionary = frames[i - 1]
		var b: Dictionary = frames[i]
		if not (a.has("weapon_q") and b.has("weapon_q")) or a.get("weapon_id") != b.get("weapon_id"):
			turns.append(-1.0)
			continue
		var qa := Quaternion(a["weapon_q"][0], a["weapon_q"][1], a["weapon_q"][2], a["weapon_q"][3])
		var qb := Quaternion(b["weapon_q"][0], b["weapon_q"][1], b["weapon_q"][2], b["weapon_q"][3])
		turns.append(rad_to_deg(qa.angle_to(qb)))
	_spikes(turns, _limit("pop_deg"), "%s turns %.1f deg at #%d", "weapon", out, "deg")
	return out


func _step(a: Dictionary, b: Dictionary, key: String) -> float:
	if not (a.has(key) and b.has(key)) or a.get("weapon_id") != b.get("weapon_id"):
		return -1.0
	return Vector3(a[key][0], a[key][1], a[key][2]).distance_to(Vector3(b[key][0], b[key][1], b[key][2]))


func _spikes(steps: Array[float], limit: float, text: String, key: String, out: Dictionary, unit: String) -> void:
	for i in steps.size():
		var v := steps[i]
		out[unit] = maxf(float(out[unit]), v)
		var before := steps[i - 1] if i > 0 else 0.0
		var after := steps[i + 1] if i + 1 < steps.size() else 0.0
		if v > limit and v > float(LIMITS["pop_ratio"]) * maxf(maxf(before, after), limit * 0.1):
			(out["at"] as Array).append(text % [key, v, i + 1])

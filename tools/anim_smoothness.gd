extends "anim_review.gd"

## The weapon half of the animation smoothness check (docs/anim-review.md, "Smoothness"): tools/anim_review.gd's capture of
## every weapon's first-person clips, recording per frame the first-person arms' bone rotations and the gun's own turn (as one more
## "weapon" bone) for the fp_ clip, and the player's third-person body's for the tp_ clip, then judging both with gs-game's
## smooth_pop, smooth_snap and smooth_bones rows. Per clip it prints `ANIMSMOOTH {json}` lines (weapon, anim, view, pass, rows).
## Run through tools/anim_smoothness.sh. A capture's other numbers (hand error, intersections) stay anim_review's.

const Smooth := preload("fc_smoothness.gd")

var _arm_poses: Array = []
var _body_poses: Array = []
var _arm_names := PackedStringArray()
var _body_names := PackedStringArray()


## The plan is anim_review's, under this script's path: one fp_ and one tp_ pair per weapon and clip.
func _list_plan() -> void:
	preload("../game/fc_weapon_roles.gd").ensure()
	var args := OS.get_cmdline_user_args()
	var table: Dictionary = AwWeaponCatalogue.table()
	var ids := ClipRules.weapon_ids()
	var only := _arg(args, "--only", "")
	if only != "":
		ids.assign(only.split(","))
	var anims: PackedStringArray = ALL_ANIMS
	var anim_arg := _arg(args, "--anims", "")
	if anim_arg != "":
		anims = anim_arg.split(",")
	var pairs: Array[PackedStringArray] = []
	for id_s in ids:
		var def: GSWeaponDef = table.get(StringName(id_s))
		if def == null:
			continue
		for a in anims:
			if _skip_reason(a, StringName(id_s), def) == "":
				pairs.append(PackedStringArray([id_s, "fp_" + a]))
				pairs.append(PackedStringArray([id_s, "tp_" + a]))
	for line in GSGameVisualQaCapture.plan_lines("res://tools/anim_smoothness.gd", pairs):
		print(line)
	print("VISUALQA_DONE %d planned" % pairs.size())
	quit(0 if not pairs.is_empty() else 2)


func _sample(time: float) -> Dictionary:
	if _frames.is_empty():
		_arm_poses = []
		_body_poses = []
	var out := super._sample(time)
	var me = client.get("player")
	var figure: GSHumanoidFigure = me.figure
	if figure != null and figure.skeleton() != null:
		_body_names = Smooth.bone_names(figure.skeleton())
		_body_poses.append(Smooth.pose_of(figure.skeleton()))
	var mounted := client.get("view_arms") as Node3D
	var arms: Object = mounted.get("arms") if mounted != null else null
	if arms is GSPlayerViewArms and (arms as GSPlayerViewArms).arms() is GSHumanoidFigure:
		var skeleton := ((arms as GSPlayerViewArms).arms() as GSHumanoidFigure).skeleton()
		var gun: Array[Quaternion] = []
		if out.has("weapon_q"):
			var q: Array = out["weapon_q"]
			gun.append(Quaternion(q[0], q[1], q[2], q[3]).normalized())
		_arm_names = Smooth.bone_names(skeleton)
		_arm_names.append("weapon")
		_arm_poses.append(Smooth.pose_of(skeleton, gun))
	return out


func _finish_clip(wdir: String, key: String, count: int) -> void:
	var anim := key.trim_prefix("fp_")
	_report(wdir.get_file(), "fp", anim, _arm_poses, _arm_names)
	_report(wdir.get_file(), "tp", anim, _body_poses, _body_names)
	super._finish_clip(wdir, key, count)


func _report(weapon: String, view: String, anim: String, poses: Array, names: PackedStringArray) -> void:
	var rows := Smooth.rows(poses, names, float(fps), anim) if not poses.is_empty() else [
		{"check": "smooth_bones", "pass": false, "value": "1", "limit": "0", "note": "no %s skeleton sampled" % view}]
	var fails := Smooth.failures(rows)
	var line := {"weapon": weapon, "anim": anim, "view": view, "frames": poses.size(), "pass": fails.is_empty(), "fail": Array(fails), "rows": rows}
	if not fails.is_empty():
		line["trace"] = Smooth.trace(poses, names)
	print("ANIMSMOOTH " + JSON.stringify(line))

extends "visual_qa.gd"

## The avatar half of the animation smoothness check (docs/anim-review.md, "Smoothness"): tools/visual_qa.gd's capture of the 20
## avatar bodies and the horde monsters, with gs-game's smooth_pop, smooth_snap and smooth_bones rows added to every clip from the
## skeleton's recorded bone rotations. A plan (--list) is visual_qa.gd's, under this script's path. Run through
## tools/anim_smoothness.sh; each clip prints a `VISUALQA {json}` line (its rows in "checks").

const Smooth := preload("fc_smoothness.gd")


func _checks(item: String, clip: String, rows: Array[Dictionary]) -> Array[Dictionary]:
	var skeleton := _skeleton(item)
	if skeleton == null:
		rows.append({"check": "smooth_bones", "pass": false, "value": "1", "limit": "0", "note": "no skeleton to sample"})
		return rows
	rows.append_array(Smooth.rows(poses, Smooth.bone_names(skeleton), float(fps), clip, lead_pose))
	return rows

extends "real_match_legacy.gd"

## The arms gate for the avatar capture (real_match_avatars.gd): the hooks gs_game_real_match_arms.gd asks of a capture, and one measurement a clip.

const ArmsMeasure := preload("../addons/gs_game/qa/gs_game_real_match_arms.gd")


## The arms gate (gs-game docs/real-match.md) on this body's first-person layer: one REALMATCH_ARMS line under the clip's name, taken after the loop
## because its pixel pass pauses the tree. A clip with no arms or weapon to measure is an error.
func _measure_arms(item: String, body: String, frame: int) -> void:
	var me := await _arm("rifle")
	if me == null or root.get_camera_3d() == null or _view_model_nodes().is_empty():
		errors += 1
		printerr("real_match_avatars: %s %s: no first-person arms or weapon to measure" % [item, body])
		return
	await ArmsMeasure.new(self).measure(item, body, frame, me, "settled")


## What the arms gate asks of a capture (GSGameRealMatch's hooks; this one is still on the legacy base).
func _view_model_nodes() -> Array[Node3D]:
	var out := _arms_nodes()
	var gun := client.get(&"view_model") as Node3D
	if is_instance_valid(gun) and gun.is_visible_in_tree():
		out.append(gun)
	return out


func _arms_nodes() -> Array[Node3D]:
	var out: Array[Node3D] = []
	var arms := client.get(&"view_arms") as Node3D
	if is_instance_valid(arms) and arms.is_visible_in_tree():
		out.append(arms)
	return out


## Always: the clip arms a rifle, so a frame without one is the defect the gate is there for.
func _draws_weapon() -> bool:
	return true


func _held_weapon(me: Node) -> String:
	return String(me.arsenal.current_def().id) if me.arsenal.current_def() != null else ""


func _weapon_slot(me: Node) -> String:
	return str(me.arsenal.current_def().slot) if me.arsenal.current_def() != null else ""


func _tag() -> String:
	return "real_match_avatars"

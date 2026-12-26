extends GSGameCheckSuite
## The first frames after a respawn show the gun in both hands, the arms already where they come to rest: no gun or grenade
## alone in the view, and no forearm stretched in from where the dead player's arm was left (judge, battle_rifle respawn; act3 frag).
const FcModTools := preload("../game/fc_mod_tools.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const ViewarmsMatch := preload("viewarms_match.gd")
const ViewarmsWrist := preload("viewarms_wrist.gd")
const HELD: Array[StringName] = [&"battle_rifle", &"frag", &"pistol", &"knife"]
## Drawn frames watched from the first one with the view up.
const FRAMES := 12
## A drawn arm's chain may differ this much from the settled one's (metres).
const CHAIN_SLACK_M := 0.08
## And an elbow this much from where it comes to rest, sway included.
const ELBOW_SLACK_M := 0.05
const STILL_FRAMES := 20

var _client: Node = null
var _dir := ""


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_dir = FcPresentation.use_scratch_settings("headless_spawn_hands")
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	_run.call_deferred()


func _run() -> void:
	var up := await _until(func() -> bool: return _client.get("player") != null and _client.get("view_arms") != null and bool(_client.call(&"is_ready_to_show")), 90.0)
	if not _check(up, "the offline client shows its player"):
		_report()
		return
	ViewarmsMatch.hold(_client)
	for id: StringName in HELD:
		await _respawn(id)
	await _spent()
	_drop_scratch()
	_report()


func _respawn(id: StringName) -> void:
	var game: Node = _client.get("game")
	var me: Node = _client.get("player")
	_arm(me, id)
	await _seconds(1.5)
	var faced: float = _client._sampler.yaw
	me.health.invulnerable = false
	# Instant respawn is the default: a wait, so the holder stays dead until respawned below.
	var wait: float = game.match_node.rules.respawn_delay_sec
	game.match_node.rules.respawn_delay_sec = 5.0
	var _dead: GSResult = FcModTools.slay(game, StringName(str(me.player_id)))
	_check(not me.is_alive(), "%s: the holder is dead" % id)
	await _seconds(0.6)
	var _back: GSResult = game.respawn_player(int(me.player_id))
	game.match_node.rules.respawn_delay_sec = wait
	me = _client.get("player")
	# Faced away from where the last life looked: whatever the arms keep from it in world axes shows.
	_client._sampler.look_at_angles(faced + 180.0, 0.0)
	_arm(me, id)
	var rows: Array[Dictionary] = []
	for i in FRAMES * 3:
		await _drawn()
		var row := _look()
		if row.gun:
			rows.append(row)
		if rows.size() >= FRAMES:
			break
	var rest := await _rest()
	_check(not rest.is_empty(), "%s: the arms come to rest after the draw" % id)
	if rest.is_empty():
		return
	print("  note  %s at rest %s" % [id, rest])
	var bare := 0
	var long := 0.0
	var off := 0.0
	var worst := -1
	for i in rows.size():
		print("  note  %s frame %d %s" % [id, i, rows[i]])
		bare += int(not rows[i].hands)
		if rows[i].hands:
			long = maxf(long, maxf(absf(rows[i].right - rest.right), absf(rows[i].left - rest.left)))
			var away := _elbow_gap(rows[i], rest)
			if away > off:
				off = away
				worst = i
	_check(rows.size() == FRAMES, "%s: the gun comes up after the respawn (%d frames seen)" % [id, rows.size()])
	_check(bare == 0, "%s: no frame after the respawn shows the weapon without a hand (%d of %d)" % [id, bare, rows.size()])
	_check(long <= CHAIN_SLACK_M, "%s: no arm is stretched in the first frames (%.3f m off its length at rest, at most %.2f)" % [id, long, CHAIN_SLACK_M])
	_check(off <= ELBOW_SLACK_M, "%s: the elbows start where they rest, not where the last life left them (%.3f m off in frame %d, at most %.2f)" % [id, off, worst, ELBOW_SLACK_M])


## The pose the arms settle in: both elbows held within a centimetre for STILL_FRAMES drawn frames. Empty when they never do.
func _rest() -> Dictionary:
	await _seconds(1.5)
	var deadline := Time.get_ticks_msec() + 15000
	var from := _look()
	var still := 0
	while Time.get_ticks_msec() < deadline:
		await _drawn()
		var now := _look()
		if now.gun and from.gun and _elbow_gap(now, from) <= 0.011:
			still += 1
			if still >= STILL_FRAMES:
				return now
		else:
			from = now
			still = 0
	return {}


func _elbow_gap(a: Dictionary, b: Dictionary) -> float:
	return maxf((a.elbow_R as Vector3).distance_to(b.elbow_R), (a.elbow_L as Vector3).distance_to(b.elbow_L))


## The last grenade thrown, the weapon before it comes back up by itself: no grenade is drawn that is not there.
func _spent() -> void:
	var me: Node = _client.get("player")
	_arm(me, &"pistol")
	await _seconds(0.5)
	var before: int = me.arsenal.current_slot()
	_arm(me, &"frag")
	await _seconds(0.5)
	var kind: StringName = me.arsenal.current_def().ammo_type
	_check(me.arsenal.ammo().count(kind) > 0 and me.arsenal.current_slot() != before, "a grenade in the pool stays in the hand")
	me.arsenal.ammo().take(kind, me.arsenal.ammo().count(kind))
	var away := await _until(func() -> bool: return me.arsenal.current_slot() == before, 3.0)
	_check(away, "the last grenade gone, the weapon before it comes back up (slot %d, wanted %d)" % [me.arsenal.current_slot(), before])


func _drop_scratch() -> void:
	var abs_dir := ProjectSettings.globalize_path(_dir)
	for f in DirAccess.get_files_at(abs_dir):
		var _gone := DirAccess.remove_absolute(abs_dir.path_join(f))
	var _removed := DirAccess.remove_absolute(abs_dir)


func _arm(me: Node, id: StringName) -> void:
	var _given: Variant = me.arsenal.give(id)
	me.arsenal.equip(me.arsenal.catalogue.get_def(id).slot)


## What is drawn this frame: the weapon, a hand, each arm's chain length and elbow in the eye's frame, and the rig's fit.
func _look() -> Dictionary:
	var out := {"gun": false, "hands": false, "right": 0.0, "left": 0.0}
	var vm: AwViewModel = _client.get("view_model")
	var arms: Node3D = _client.get("view_arms")
	if vm == null or arms == null or vm.is_scoped():
		return out
	var rig: GSPlayerViewArms = arms.get(&"arms")
	var skeleton := (rig.arms() as GSHumanoidFigure).skeleton()
	var hands := rig.hands()
	out.art = vm.get(&"_art").id if vm.get(&"_art") != null else &""
	out.gun = vm.is_visible_in_tree()
	out.hands = not hands.is_empty() and hands[0].is_visible_in_tree()
	out.body = rig.arms().is_visible_in_tree()
	out.right = snappedf(ViewarmsWrist.arm_length(skeleton, "R"), 0.001)
	out.left = snappedf(ViewarmsWrist.arm_length(skeleton, "L"), 0.001)
	var eye: Transform3D = (_client.get("player").camera as Camera3D).global_transform.affine_inverse()
	for side: String in ["R", "L"]:
		out["elbow_" + side] = (eye * (skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone("LowerArm." + side)).origin)).snapped(Vector3.ONE * 0.01)
	if not hands.is_empty():
		out.hand = (eye * hands[0].global_position).snapped(Vector3.ONE * 0.01)
	out.gun_at = (eye * (vm.get(&"_animated") as Node3D).global_position).snapped(Vector3.ONE * 0.01) if vm.get(&"_animated") != null else Vector3.INF
	out.ticks = rig.get(&"_ticks")
	return out


func _drawn() -> void:
	await get_tree().process_frame
	await get_tree().create_timer(0.0).timeout


func _seconds(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await get_tree().process_frame
	return false

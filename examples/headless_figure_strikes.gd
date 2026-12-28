extends RefCounted
## A blade's slash and a grenade's throw as others see them: the hand travels, and comes back.

const FcPlayer := preload("../game/fc_player.gd")

const FRAMES := 70

var suite: GSGameCheckSuite


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run(target: FcPlayer) -> void:
	if not ClassDB.class_exists(&"GSSimFigureStrike"):
		print("  skipped: strikes are posed by GameSpice Sim, and this library has no GSSimFigureStrike")
		return
	var was: Array = [target.mirrored, target.mirror_weapon, target.mirror_fire_seq, target.mirror_fire_kind]
	target.mirrored = true
	var slash: Array = await _strike(target, &"knife", AwWeaponNet.KIND_SWING)
	suite._check(slash[0] > 0.3 and slash[1] < 0.05, "a knife slash by others sweeps the hand across and back",
			"%.2f m travelled, %.2f m left over" % [slash[0], slash[1]])
	var throw: Array = await _strike(target, &"frag", AwWeaponNet.KIND_THROW)
	suite._check(throw[0] > 0.4 and throw[2] > 0.1, "a grenade throw by others takes the hand up over the shoulder",
			"%.2f m travelled, %.2f m above the shoulder" % [throw[0], throw[2]])
	target.mirrored = was[0]
	target.mirror_weapon = was[1]
	target.mirror_fire_seq = was[2]
	target.mirror_fire_kind = was[3]
	_wire_pitch_and_emote_cancel(target)


## Others' view of a player: a level pitch off the wire (359.9) stays level, and a shot ends an emote.
func _wire_pitch_and_emote_cancel(target: FcPlayer) -> void:
	var state := target.controller.state
	var was: Array = [state.pitch, target.mirrored, target.mirror_fire_seq]
	state.pitch = 359.9
	target._animate_figure(state, 1.0 / 60.0)
	suite._check(absf(target.figure.aim_pitch) < 0.01, "a wrapped replicated pitch reads level", "aim %.2f" % target.figure.aim_pitch)
	target.mirrored = true
	target.figure.play_action(&"dance")
	var playing: bool = target.figure.action == &"dance"
	target.mirror_fire_seq += 1
	target._animate_figure(state, 1.0 / 60.0)
	suite._check(playing and target.figure.action == &"", "a shot ends an emote", str(target.figure.action))
	state.pitch = was[0]
	target.mirrored = was[1]
	target.mirror_fire_seq = was[2]
	target._animate_figure(state, 1.0 / 60.0)


## One use of [param id]: how far the hand gets from where it was, how far off it ends and how high over the shoulder.
func _strike(target: FcPlayer, id: StringName, kind: int) -> Array:
	var fig: Node3D = target.figure
	var sk: Skeleton3D = fig.skeleton()
	var at := func(bone: String) -> Vector3:
		return fig.global_transform.affine_inverse() * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone(bone)).origin)
	target.mirror_weapon = id
	target.mirror_fire_kind = AwWeaponNet.KIND_SHOT
	var _e := (target.held as AwWorldModel).equip(AwWeaponArtTable.get_art(id))
	await _play(target, FRAMES, Callable())
	var rest: Vector3 = at.call("Middle1.R")
	var seen := [0.0, 0.0, -10.0]
	target.mirror_fire_kind = kind
	target.mirror_fire_seq += 1
	await _play(target, FRAMES, func() -> void:
		var hand: Vector3 = at.call("Middle1.R")
		seen[0] = maxf(seen[0], hand.distance_to(rest))
		seen[2] = maxf(seen[2], hand.y - (at.call("UpperArm.R") as Vector3).y))
	seen[1] = (at.call("Middle1.R") as Vector3).distance_to(rest)
	return seen


func _play(target: FcPlayer, frames: int, each: Callable) -> void:
	for i in frames:
		target._animate_figure(target.controller.state, 1.0 / 60.0)
		await suite.get_tree().process_frame
		if each.is_valid():
			each.call()

extends RefCounted

## Every gun as others see it held still: the firing hand up (a heavy's too), the gun clear of the head, a two-handed gun's fore-end
## under the support hand. A blade or a grenade is held up in front with both hands, not at the sides of a spread idle.
## Run alone with `headless_figure_fit.tscn -- --holds`.

const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerFigure := preload("../game/fc_player_figure.gd")
const FigureCarry := preload("headless_figure_carry.gd")
const FigureForeEnd := preload("headless_figure_fore_end.gd")

const SETTLE := 60
## The least height of the firing palm, as a share of the way from the Hips bone to the gun arm's.
const MIN_HAND_SHARE := 1.0
## The one exception, the stock body's low ready ([method FcPlayerFigure._carry_styles]): its chin is just over its shoulder (0.83 m on a 1.8 m
## figure, the chin near 0.96 m), so a palm at shoulder height stood the gun across the face. A long gun or sidearm is held low on purpose,
## only clear over the hips; the sniper and the launcher stay higher. Every other body and style keeps [constant MIN_HAND_SHARE].
const MIN_LOW_READY_HAND_SHARE := 0.2
const MIN_LOW_READY_SHOULDERED_SHARE := 0.6
## The nearest any of the gun may come to the middle of the head (metres).
const MIN_HEAD_CLEAR_M := 0.12
## The head's middle over its bone (metres).
const HEAD_UP_M := 0.08
## A blade's or grenade's hand: the least it stands ahead of the hips, and the free hand likewise (metres).
const MIN_READY_AHEAD_M := 0.2
const MIN_FREE_AHEAD_M := 0.1
## The most the two hands may stand apart, side to side (metres).
const MAX_READY_SPREAD_M := 0.5

var suite: GSGameCheckSuite


func _init(p_suite: GSGameCheckSuite) -> void:
	suite = p_suite


func run(target: FcPlayer) -> void:
	print("arena: every weapon held by others, up and clear of the head")
	var catalogue := target.weapon_catalogue()
	var held := target.held as AwWorldModel
	var fig: Node3D = target.figure
	var sk: Skeleton3D = fig.skeleton()
	for id: StringName in catalogue.ids():
		var slot := catalogue.get_def(id).slot
		var art := AwWeaponArtTable.get_art(id)
		if art == null:
			continue
		var fisted := slot == AwWeaponIds.SLOT_MELEE or slot == AwWeaponIds.thrown_slot()
		var was: Variant = held.get(&"_weapon")
		var _e := held.equip(art)
		held.visible = true
		var kind := FcPlayer._carry_class(id)
		fig.carry.set_class(kind)
		fig.set_hold(FcPlayer.HOLD_MELEE if fisted else FcPlayer.HOLD_GUN)
		for i in SETTLE:
			fig.set_motion({"sprinting": false, "velocity": Vector3.ZERO, "alive": true, "aim": 0.0, "crouched": false, "crouch": 0.0})
			target._follow_fore_end(false)
			fig.animate(0.0, 1.0 / 60.0)
			await suite.get_tree().process_frame
		var guns := _guns_shown(target)
		var left: bool = is_instance_valid(was) and was != held.get(&"_weapon") and (was as Node3D).is_visible_in_tree()
		suite._check(guns == 1 and not left, "%s held by others: the body shows one gun (%d gun models%s)" % [id, guns, ", the last weapon's mesh still in it" if left else ""])
		if fisted:
			_check_fisted(id, fig, sk)
			continue
		var inv: Transform3D = fig.global_transform.affine_inverse()
		var hips: float = (inv * _bone(sk, "Hips")).y
		var shoulder: float = (inv * _bone(sk, "UpperArm.R")).y
		var share := ((inv * FigureCarry._firing_palm(sk)).y - hips) / (shoulder - hips)
		var least := MIN_HAND_SHARE
		if fig.carry.style != null and fig.carry.style == FcPlayerFigure._carry_styles().get(kind):
			least = MIN_LOW_READY_SHOULDERED_SHARE if kind == &"sniper" or kind == &"launcher" else MIN_LOW_READY_HAND_SHARE
		suite._check(share >= least, "%s held by others: the firing hand is up (%.2f of hips to shoulder, at least %.2f)" % [id, share, least])
		var head := _bone(sk, "Head") + fig.global_basis.y.normalized() * HEAD_UP_M
		var near := _nearest(held, head)
		suite._check(near >= MIN_HEAD_CLEAR_M, "%s held by others: the gun is clear of the head (%.3f m, at least %.2f)" % [id, near, MIN_HEAD_CLEAR_M])
		if fig.carry.style != null and fig.carry.style.two_handed:
			var gap := FigureCarry._support_gap(fig, held)
			suite._check(gap < FigureCarry.MAX_SUPPORT_GAP_M, "%s held by others: the support hand is on the fore-end (%.3f m off, under %.2f)" % [id, gap, FigureCarry.MAX_SUPPORT_GAP_M])


func _check_fisted(id: StringName, fig: Node3D, sk: Skeleton3D) -> void:
	var inv: Transform3D = fig.global_transform.affine_inverse()
	var hips := inv * _bone(sk, "Hips")
	var hand := inv * FigureCarry._firing_palm(sk)
	var free := inv * FigureForeEnd.support_palm(sk)
	var ahead := hips.z - hand.z
	var free_ahead := hips.z - free.z
	suite._check(ahead >= MIN_READY_AHEAD_M and free_ahead >= MIN_FREE_AHEAD_M, "%s held by others: both hands are up in front (%.2f and %.2f m ahead of the hips)" % [id, ahead, free_ahead])
	var spread := absf(hand.x - free.x)
	suite._check(spread <= MAX_READY_SPREAD_M, "%s held by others: the arms are not spread (hands %.2f m apart, at most %.2f)" % [id, spread, MAX_READY_SPREAD_M])


## Gun models drawn anywhere on [param body]: one in the hand, none slung, stowed or left over from a rebuild.
static func _guns_shown(body: Node) -> int:
	var shown := 0
	for node: Node in body.find_children("*", "Node3D", true, false):
		if node is AwWorldModel and (node as Node3D).is_visible_in_tree():
			shown += 1
	return shown


static func _bone(sk: Skeleton3D, bone: String) -> Vector3:
	return sk.global_transform * sk.get_bone_global_pose(sk.find_bone(bone)).origin


## Metres from [param point] to the nearest vertex of the gun as drawn.
static func _nearest(held: AwWorldModel, point: Vector3) -> float:
	var best := INF
	for mi: MeshInstance3D in held.find_children("*", "MeshInstance3D", true, false):
		if not mi.is_visible_in_tree() or mi.top_level or mi.mesh == null:
			continue
		var xf := mi.global_transform
		for v: Vector3 in mi.mesh.get_faces():
			best = minf(best, (xf * v).distance_to(point))
	return best

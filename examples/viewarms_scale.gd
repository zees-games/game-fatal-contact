extends RefCounted
## headless_viewarms' "is the gun drawn big enough against the glove holding it" measure, split out for the file size gate.

## The real match judge read the revolver's firing glove as 2.5 times the size of the frame it held, a mitten over a toy (FC lane
## B rm12 revolver D1, 2026-12-18). Longest extent of the gun's drawn triangles along its bore over the firing glove's wrist to
## middle finger tip as drawn (the arms' depth factor shortens the hand, so the number is larger than a real revolver's 1.5).
## Calibrated on the real hip pose: the judged view scale 0.75 measures about 4.2, the fixed 0.9 measures 5.05.
const GUN_HANDS_MIN := 4.6

## Guns checked: the real-match six whose glove the judge read as too big.
const WEAPONS: Array[StringName] = [&"revolver"]


static func check(suite: Node, id: StringName) -> void:
	if not id in WEAPONS:
		return
	var s := measure(suite._client, Callable(suite, &"_weapon_tris"))
	if not suite._check(not s.is_empty(), "%s hip: a firing hand and gun are drawn" % id):
		return
	suite._check(s.ratio >= GUN_HANDS_MIN, "%s hip: the gun is drawn at least %.1f hand lengths long, not a toy in a mitten (%.2f: gun %.3f m, hand %.3f m)" % [id, GUN_HANDS_MIN, s.ratio, s.gun, s.hand])


## {ratio, gun, hand}, or {} when no firing hand or gun is drawn. [param tris_of] is headless_viewarms' _weapon_tris.
static func measure(client: Node, tris_of: Callable) -> Dictionary:
	var held: GSPlayerViewArms = (client.get("view_arms") as Node3D).get(&"arms")
	var hands := held.hands()
	if hands.is_empty() or not hands[0].is_visible_in_tree():
		return {}
	var hand: GSViewHand = hands[0]
	var weapon: Node3D = (client.get("view_model") as Node).get(&"_weapon")
	var tris: PackedVector3Array = tris_of.call(weapon)
	if tris.is_empty():
		return {}
	# Along the gun's own bore (-Z of the weapon node), so a gun turned in the frame is not measured across its box's diagonal.
	var bore := weapon.global_transform.basis.z.normalized()
	var near := INF
	var far := -INF
	for p in tris:
		near = minf(near, p.dot(bore))
		far = maxf(far, p.dot(bore))
	var gun := far - near
	# The arms are drawn pulled toward the eye by the arms' depth factor (FcViewArms.drawn_depth); the hand as seen is that long.
	var k: float = (client.get("view_arms") as Node3D).get(&"_depth")
	var length := hand.global_position.distance_to(hand.global_transform * hand.tip(&"middle")) * k
	if length <= 0.0:
		return {}
	return {"ratio": gun / length, "gun": gun, "hand": length}

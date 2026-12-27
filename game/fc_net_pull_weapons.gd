extends RefCounted
## A player's weapon fields for a net gs-sim leaves to script (its own hooks), and the fitting's wire number gs-sim asks for.
## Static; takes the net as an Object because a typed reference back to [code]FcPlayerNet[/code] would make the two scripts
## a compile cycle.

const FcContent := preload("fc_content.gd")


## [member FcPlayerNet.net_fitted] for [param slot] (held in [param a]; null for none): its fitting's code where the
## attachments' codes fit the wire, else 0.
static func fitted_code(a: GSWeaponArsenal, slot: GSWeaponSlot) -> int:
	if slot == null or a.attachments == null or slot.fitting == null:
		return 0
	var base := a.catalogue.get_def(slot.id())
	if base != null and a.attachments.code_bits(base) <= GSWeaponNetSync.FITTED_BITS:
		return a.attachments.encode(base, slot.fitting)
	return 0


## The rig's fields: gs-weapon's three and the pack's four (or gs-weapon's alone without a rig), then the wind-up.
static func pull_script(net: Object, rig: AwWeaponRig, arsenal: GSWeaponArsenal, windup: float) -> void:
	if rig != null:
		AwWeaponNet.pull(rig, net)
	else:
		GSWeaponNetSync.pull(arsenal, net)
	# The knife throw's wind-up rides the charge draw: at least 1 while winding, so 0 still means not winding.
	if windup >= 0.0:
		net.net_charge = maxi(1, roundi(clampf(windup, 0.0, 1.0) * AwWeaponNet.CHARGE_MAX))


## Writes [member FcPlayerNet.net_weapon].
static func pull_content(net: Object, arsenal: GSWeaponArsenal) -> void:
	var def := arsenal.current_def() if arsenal != null else null
	net.net_weapon = FcContent.weapon_index(def.id if def != null else &"")

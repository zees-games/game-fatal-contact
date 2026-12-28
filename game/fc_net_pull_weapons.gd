extends RefCounted
## The wire number of a weapon's fitting, which gs-sim's net pulls ask for.


## [member FcPlayerNet.net_fitted] for [param slot] (held in [param a]; null for none): its fitting's code where the
## attachments' codes fit the wire, else 0.
static func fitted_code(a: GSWeaponArsenal, slot: GSWeaponSlot) -> int:
	if slot == null or a.attachments == null or slot.fitting == null:
		return 0
	var base := a.catalogue.get_def(slot.id())
	if base != null and a.attachments.code_bits(base) <= GSWeaponNetSync.FITTED_BITS:
		return a.attachments.encode(base, slot.fitting)
	return 0

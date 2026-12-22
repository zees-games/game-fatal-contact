extends RefCounted
## Puts a spent throwable away. The arsenal only leaves an empty weapon on the next press of fire, so after the last grenade the
## view drew up one more that was not there, over a 0 on the ammunition plate.

var _ticks := 0


## The slot to ask for this tick (0 for none), once the throw's follow-through is over: [param last], or the first other slot
## carried. A request, like a key press: the server still makes the switch. Asked again each wait while it is not answered.
func wanted(arsenal: GSWeaponArsenal, last: int) -> int:
	var held := arsenal.current_slot()
	var def: GSWeaponDef = arsenal.current_def() if held == AwWeaponIds.thrown_slot() else null
	if def == null or not def.uses_ammo() or def.uses_magazine() or def.infinite_reserve \
			or arsenal.ammo().count(def.ammo_type) >= def.cost_per_use:
		_ticks = 0
		return 0
	_ticks += 1
	if _ticks < maxi(1, arsenal.ticks_for(def, def.use_interval_ticks) >> 1):
		return 0
	_ticks = 0
	if last != held and arsenal.slot_at(last) != null:
		return last
	for slot in arsenal.slots():
		if slot != held:
			return slot
	return 0

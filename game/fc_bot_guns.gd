extends "fc_bots_world.gd"

## Which carried gun a bot holds for the fight: reach, ammo to pay for a shot, primary before sidearm.


## Draws the carried gun that suits the fight: one that reaches the target (`params.max_range`) and
## can still pay for a shot, the primary before the sidearm, the sidearm inside [constant GUN_CLOSE]
## when the primary is scoped. Only for a bot that drew a kit; checked one tick in [constant GUN_CHECK_EVERY].
static func _choose_gun(bot: FcPlayer, mind: Mind, world: World, me: GSBotContact, intent: GSBotIntent, fire: GSWeaponCommand, tick: int) -> void:
	if mind.throw_stage != 0 or fire.slot != 0:
		return
	var want := gun_wanted(bot, mind, world, me, intent, tick)
	if want > 0:
		fire.slot = want


## The slot [method _choose_gun] would draw at [param tick], 0 for no change.
static func gun_wanted(bot: FcPlayer, mind: Mind, world: World, me: GSBotContact, intent: GSBotIntent, tick: int) -> int:
	if (tick + mind.seed) % GUN_CHECK_EVERY != 0:
		return 0
	var arsenal := bot.arsenal
	if arsenal == null or me == null or arsenal.is_switching() or not bot.is_alive():
		return 0
	var dist := -1.0
	if intent.target_id >= 0:
		var target := world.contact(intent.target_id)
		if target != null:
			dist = target.position.distance_to(me.position)
	var want := gun_for(arsenal, dist)
	return want if want != arsenal.current_slot() else 0


## The slot of the gun to hold against a target [param dist] metres off (-1 for none), or 0 for no
## change: the held gun while it suits, else a suiting primary, a suiting sidearm, the longest reach.
static func gun_for(arsenal: GSWeaponArsenal, dist: float) -> int:
	var held := arsenal.current_slot()
	# With nobody to shoot, a bot holding its sidearm goes back to the primary.
	if _gun_suits(arsenal, held, dist) and (dist >= 0.0 or _gun_kind(held) != 2):
		return 0
	var best := 0
	var longest := 0
	for slot in arsenal.slots():
		var kind := _gun_kind(slot)
		if kind == 0 or not _can_pay(arsenal, slot):
			continue
		if _gun_suits(arsenal, slot, dist) and (best == 0 or kind < _gun_kind(best)):
			best = slot
		if longest == 0 or _gun_range(arsenal, slot) > _gun_range(arsenal, longest):
			longest = slot
	# Nothing reaches: the longest gun at least gets the bot into the fight.
	if best == 0:
		best = longest
	return 0 if best == held else best


## Whether the gun in [param slot] can shoot a target [param dist] metres off (-1 for none).
static func _gun_suits(arsenal: GSWeaponArsenal, slot: int, dist: float) -> bool:
	if _gun_kind(slot) == 0 or not _can_pay(arsenal, slot):
		return false
	if dist < 0.0:
		return true
	if dist > _gun_range(arsenal, slot):
		return false
	return dist >= GUN_CLOSE or not arsenal.slot_at(slot).def.has_tag(AwWeaponIds.TAG_SCOPED)


## 1 for a primary or heavy, 2 for a sidearm, 0 for what is not a gun (melee, throwables).
static func _gun_kind(slot: int) -> int:
	var rank := FcContent.give_rank(slot)
	if rank == 0 or rank == 3:
		return 0
	return 2 if rank == 2 else 1


## How far the gun in [param slot] reaches, metres; unbounded when the weapon does not say.
static func _gun_range(arsenal: GSWeaponArsenal, slot: int) -> float:
	var held := arsenal.slot_at(slot)
	if held == null or held.def == null:
		return 0.0
	return float(held.def.params.get(&"max_range", INF))


## Whether the weapon in [param slot] can pay for a shot, from its magazine or its reserve.
static func _can_pay(arsenal: GSWeaponArsenal, slot: int) -> bool:
	var held := arsenal.slot_at(slot)
	if held == null or held.def == null:
		return false
	var def := held.def
	if not def.uses_ammo() or def.infinite_reserve:
		return true
	if def.uses_magazine() and held.magazine >= def.cost_per_use:
		return true
	return arsenal.ammo().has(def.ammo_type, def.cost_per_use)


## Whether [param arsenal] holds a throwable it can pay for.
static func _has_throwable(arsenal: GSWeaponArsenal) -> bool:
	var slot := arsenal.slot_at(AwWeaponIds.thrown_slot())
	if slot == null or slot.def == null:
		return false
	var def := slot.def
	if not def.uses_ammo():
		return true
	if def.uses_magazine():
		return slot.magazine >= def.cost_per_use
	return def.infinite_reserve or arsenal.ammo().has(def.ammo_type, def.cost_per_use)

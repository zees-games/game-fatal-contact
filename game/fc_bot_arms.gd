extends RefCounted

## [method GSBotArms.loadout_of] for this game's own arsenal: the same dictionary to the bit, read through typed fields. The
## generic reader names no weapon class, so each weapon it rates costs a dozen calls and reads by name; a bot in a fight
## has its loadout read again after every shot (bcg_arm). headless_bot_state compares both.

## False reads through [method GSBotArms.loadout_of] (cvar `bot_typed_loadout`).
static var enabled: bool = true
## Loadouts read here since start.
static var read: int = 0


## [code]{slot: {value, ammo}}[/code] of what [param arsenal] carries. [param rated] keeps each definition's
## [method GSBotArms.rate], the store the caller's rater reads and writes.
static func loadout_of(arsenal: GSWeaponArsenal, rated: Dictionary[Object, float]) -> Dictionary:  # perf-lint: allow untyped_array the shape gs-bot reads; a typed dictionary is not equal to its reader to the bit; freed-key: allow weapon definitions are Resources
	var out := {}
	read += 1
	var ammo := arsenal.ammo()
	for slot in range(1, 10):
		var held := arsenal.slot_at(slot)
		if held == null:
			continue
		var def := held.def
		if def == null:
			continue
		if not rated.has(def):
			rated[def] = GSBotArms.rate(def)
		var left := 1.0
		if not def.infinite_reserve:
			var type := def.ammo_type
			var reserve := ammo.count(type) if ammo != null and type != &"" else 0
			left = clampf(float(held.magazine + reserve) / float(maxi(def.magazine + def.reserve_cap(), 1)), 0.0, 1.0)
		out[slot] = {"value": rated[def], "ammo": left}
	return out

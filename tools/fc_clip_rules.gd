extends RefCounted

## Which weapon clips the capture tools can play, shared by tools/anim_review.gd and tools/real_match.gd so their
## scene matrix plans (--list, docs/anim-review.md) and their captures skip the same clips for the same reason.


## Every catalogue weapon id, sorted (game/fc_weapon_roles.gd must be ensured first).
static func weapon_ids() -> Array[String]:
	var out: Array[String] = []
	for id: StringName in AwWeaponCatalogue.table():
		out.append(str(id))
	out.sort()
	return out


## Why weapon [param id] has no clip [param clip] ("" when it has one). A real match's "reload" is the empty reload.
static func skip_reason(clip: String, id: StringName, def: GSWeaponDef) -> String:
	match clip:
		"reload", "reload_empty", "reload_tactical":
			if not def.uses_magazine():
				return "no magazine"
			if clip == "reload_tactical" and def.magazine <= 1:
				return "single-shot magazine"
		"ads":
			var art: AwWeaponVisual = AwWeaponArtTable.get_art(id)
			if art == null or not art.aim_enabled:
				return "weapon has no aim-down-sights"
		"bolt":
			var art: AwWeaponVisual = AwWeaponArtTable.get_art(id)
			if art == null or art.cycle_time <= 0.0:
				return "weapon has no cycle"
		"throw":
			if id != &"knife":
				return "only the knife is thrown with a wind-up"
	return ""


## Whether a clip of [param def] is filmed on its fire press as a gun that shoots once per press (semi): its shot lands
## on the press tick, so the frame is saved a beat after it. A melee weapon is semi too, but its swing needs the longer
## melee wait: filmed 0.04 s after the press the knife never showed a slash in 30 frames (FC knife judge 2026-12-18 D4).
static func one_per_press(def: GSWeaponDef) -> bool:
	return def != null and def.fire_mode == GSWeaponDef.Fire.SEMI and not def.tags.has(&"melee")


## Seconds after a melee press when the view model's swing is at its widest (the key turned furthest off the hold, at
## the family's swing time): when a knife clip is filmed. At gs-game's 0.12 s the blade had barely left the hold, and 30
## frames showed no slash on any camera (FC knife judge 2026-12-18 D1); the swing's big keys are at about 0.16-0.21 s.
static func swing_peak_wait() -> float:
	var tun := AwWeaponPoseTunables.new()
	var best_t := 0.0
	var best := -1.0
	for key: Array in tun.swing_keys:
		var turn: float = (key[2] as Vector3).length()
		if turn > best:
			best = turn
			best_t = float(key[0])
	return best_t * tun.swing_seconds

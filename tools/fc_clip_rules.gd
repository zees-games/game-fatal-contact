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

extends GSGameRealMatch

## The real-match capture (docs/real-match-review.md) on gs-game's GSGameRealMatch: the shipped client (res://game/fc.tscn, offline, its own HUD,
## the shipped video settings or the low tier) playing a real map in free-for-all or team deathmatch with bots, one clip per weapon.
## Each weapon also prints one REALMATCH line: the HUD's weapon name against the drawn model's name (a mismatch fails the run).
##   godot --path . --script tools/real_match.gd -- --maps m1,m2 --modes ffa,tdm --tiers default,low --weapons rifle,revolver --bots 4 [--local-packs DIR] [--poi x,y,z]

const FcPresentation := preload("../game/fc_presentation.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

## Settings the low tier sets (the shipped default tier sets none: it is the build's own).
const LOW_TIER := {&"fx_quality": 0, &"texture_quality": 0, &"render_scale": 0.5}
## Weapons given before each clip's own and swapped through ([member SWAP_ROUNDS] times every slot) before it is held.
const SWAP_KIT: Array[StringName] = [&"knife", &"derringer", &"lmg", &"frag"]
const SWAP_ROUNDS := 3
const LAUNCHER_CLIPS: Array[String] = ["quad_launcher", "grenade_launcher", "rocket_launcher"]
const LAUNCHER_WAIT := 0.04


func _scene() -> String:
	return "res://game/fc.tscn"


func _default_modes() -> PackedStringArray:
	return PackedStringArray(["ffa", "tdm"])


func _default_clips() -> PackedStringArray:
	return "pistol,revolver,smg,rifle,shotgun,sniper,minigun,knife".split(",")


func _scratch() -> Variant:
	return FcPresentation.use_scratch_settings("real_match")


## Mounts the pack the way a fetched one is, so the map draws from the pack's own manifest, worlds/<id>/ and bundled models.
func _mount_pack(id: String, dir: String) -> GSResult:
	return FcImportedMaps.add_mounted(StringName(id), dir)


func _default_maps() -> PackedStringArray:
	var out := PackedStringArray()
	for id in super():
		if not id.begins_with("surf_"):
			out.append(id)
	return out


func _apply_tier(tier: String) -> void:
	if tier != "low":
		return
	while client.get("presentation") == null or client.presentation.get("settings") == null:
		await _seconds(0.25)
	var settings: Object = client.presentation.settings
	for key: StringName in LOW_TIER:
		var res: GSResult = settings.set_value(key, LOW_TIER[key])
		if not res.ok:
			errors += 1
			printerr("real_match: low tier setting %s refused: %s" % [key, str(res.error)])
	await _seconds(1.0)


## Launcher clips (muzzle flash lasts 0.06 s, the view kick peaks soon after) are filmed a beat after the press, like a
## swing: a frame saved on the press tick never showed the flash or the kick. The wait is set before the harness reads it.
func _is_melee(me: Node, clip: String) -> bool:
	if LAUNCHER_CLIPS.has(clip):
		melee_wait = LAUNCHER_WAIT
		return true
	melee_wait = MELEE_WAIT
	return super(me, clip)


func _armed(me: Node, weapon: String) -> bool:
	if not super(me, weapon):
		return false
	var held: Object = me.arsenal.current_def()
	return held != null and held.id == StringName(weapon)


func _arm(weapon: String) -> Node:
	var me: Node = await super(weapon)
	if me == null:
		return null
	me.health.invulnerable = true
	# Filmed after swaps through every slot of a full kit: the arms grew on each draw in a real match until a
	# derringer's glove filled the screen (owner frame, 2026-12-02), which a clip drawn once never showed.
	for id: StringName in SWAP_KIT:
		var _kit: GSResult = me.arsenal.give(id)
	var given: GSResult = me.arsenal.give(StringName(weapon))
	if not given.ok:
		return null
	for _round in SWAP_ROUNDS:
		for slot: int in me.arsenal.slots():
			me.arsenal.equip(slot)
			await _seconds(0.5)
	me.hold(int(me.arsenal.catalogue.get_def(StringName(weapon)).slot))
	await _seconds(2.0)
	return me


## The HUD's weapon name (fire-mode suffix allowed) against the drawn model: the arsenal's def for that id.
func _check_hud(item: String, weapon: String, me: Node) -> void:
	var drawn: StringName = client.view_model.equipped() if client.view_model != null else &""
	var def: Object = me.arsenal.catalogue.get_def(drawn) if drawn != &"" else null
	var held: Object = me.arsenal.current_def()
	var hud_name: String = client.hud.ammo.weapon_name if client.hud != null and client.hud.ammo != null else ""
	var want: String = def.display_name if def != null else ""
	var ok: bool = want != "" and drawn == StringName(weapon) and held != null and held.id == StringName(weapon) \
		and hud_name.to_upper().begins_with(want.to_upper())
	if not ok:
		errors += 1
	print("REALMATCH " + JSON.stringify({"item": item, "weapon": weapon, "held": str(held.id) if held != null else "", "drawn": str(drawn),
		"drawn_name": want, "hud": hud_name, "ok": ok}))

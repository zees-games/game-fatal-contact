extends RefCounted

## What a walking player is heard carrying (gs-audio's gear layer, API 34): the held weapon names the class, and where
## it does not (a grenade, empty hands) what they wear does. Asked on a change only, never per frame.

const FcAvatars := preload("fc_avatars.gd")
const FcPlayer := preload("fc_player.gd")

## Body parts that are a soldier's kit: tactical gear when nothing in hand says otherwise. A game may add its own.
static var kit_bodies: Array[StringName] = [&"fc_body_trooper", &"arena_body_trooper"]


## The class [param def] is heard as, empty where the weapon does not say.
static func of_weapon(def: GSWeaponDef) -> StringName:
	if def == null:
		return &""
	var slot := def.slot
	if slot == AwWeaponIds.SLOT_MELEE:
		return &"melee"
	if slot == AwWeaponIds.SLOT_SIDEARM:
		return &"pistol"
	if slot == AwWeaponIds.SLOT_PRIMARY:
		return &"rifle"
	if slot == AwWeaponIds.big_gun_slot():
		return &"heavy"
	return &""


## The class [param player] is heard as now: a mirrored player's weapon is the snapshot's, a simulated one's its arsenal's.
static func of_player(player: FcPlayer) -> StringName:
	var def: GSWeaponDef = null
	var arsenal := player.arsenal
	if arsenal != null:
		if not player.mirrored:
			def = arsenal.current_def()
		elif player.mirror_weapon != &"" and arsenal.catalogue != null:
			def = arsenal.catalogue.get_def(player.mirror_weapon)
	var held := of_weapon(def)
	return held if held != &"" else of_worn(player)


## Armour, a parachute on the back or a soldier's body; anybody else walks in light kit.
static func of_worn(player: FcPlayer) -> StringName:
	if player.chute_worn or (player.health != null and player.health.armour > 0.0):
		return &"tactical"
	if player.avatar != null and kit_bodies.has(player.avatar.part_in(FcAvatars.SLOT_BODY)):
		return &"tactical"
	return &"light"

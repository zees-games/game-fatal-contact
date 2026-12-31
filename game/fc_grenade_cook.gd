extends RefCounted
## A grenade with its pin out. The fuse runs from the press: it cannot be put away or dropped, it goes off in the hand
## when the fuse ends, and a holder who dies with it lets a live one fall. Players are untyped (their scripts preload this);
## the arsenal is read through [code]_charge_started[/code], which every pinned gs-weapon has (its accessor is newer).

## What the holder takes from an explosive that went off in their hand: past any health and armour, still through the
## damage rules, so a server with self damage off keeps them alive.
const IN_HAND_DAMAGE := 100000.0


static func is_pinned(def: GSWeaponDef) -> bool:
	return def != null and def.slot == AwWeaponIds.thrown_slot() and def.fire_mode == GSWeaponDef.Fire.CHARGE \
		and def.params.has(&"fuse_ticks")


## Whether the throwable is up. Such a player takes the whole script turn, so that [code]GSSimOwnTick.tail[/code] is over every
## tick of a cook: the settled and quiet lanes and gs-sim's weapon turns all go past it.
static func in_hand(player) -> bool:
	return player.arsenal != null and player.arsenal.current_slot() == AwWeaponIds.thrown_slot()


## Whether [param spawn] is a grenade whose fuse ran out before it was thrown.
static func went_off_in_hand(spawn: GSWeaponSpawn) -> bool:
	return spawn.fuse_ticks <= 0 and spawn.meta.has("cooked_ticks")

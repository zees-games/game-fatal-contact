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


## The tick the pin came out on, or -1 with no pin out.
static func pin_tick(player) -> int:
	var arsenal: GSWeaponArsenal = player.arsenal
	if arsenal == null:
		return -1
	var since := int(arsenal.get(&"_charge_started"))
	return since if since >= 0 and is_pinned(arsenal.current_def()) else -1


## The holder died with the pin out: what is left of the fuse runs on the ground. Server only. True when that was the
## last one, so there is no weapon left to drop.
static func drop_live(game, player) -> bool:
	player.nade_latch = false
	var since := pin_tick(player)
	if since < 0 or not game.is_authority or game.projectiles == null:
		return false
	var arsenal: GSWeaponArsenal = player.arsenal
	var def: GSWeaponDef = arsenal.current_def()
	var b := def.tuning as GSWeaponBallistics
	if b == null or (def.uses_ammo() and arsenal.ammo().take(def.ammo_type, def.cost_per_use) <= 0):
		return false
	var fuse := arsenal.ticks_for(def, int(def.params[&"fuse_ticks"]))
	var left := maxi(1, fuse - (game._tick - since))
	var spawn := GSWeaponSpawn.make(StringName(def.params.get(&"projectile_id", def.id)), player.muzzle_position(),
		player.controller.state.velocity * 0.5, player.player_id)
	spawn.tick = game._tick
	spawn.fuse_ticks = left
	spawn.damage = b.damage
	spawn.damage_type = b.damage_type
	spawn.gravity_scale = maxf(b.gravity_scale, 1.0)
	spawn.radius = b.radius
	spawn.life_ticks = maxi(arsenal.ticks_for(def, b.life_ticks), left + 1)
	spawn.splash_radius = b.splash_radius
	spawn.splash_damage = b.splash_damage
	spawn.meta[&"dropped"] = true
	game.projectiles.launch(spawn)
	return def.uses_ammo() and arsenal.ammo().count(def.ammo_type) < def.cost_per_use


## Whether [param spawn] is a grenade whose fuse ran out before it was thrown.
static func went_off_in_hand(spawn: GSWeaponSpawn) -> bool:
	return spawn.fuse_ticks <= 0 and spawn.meta.has("cooked_ticks")

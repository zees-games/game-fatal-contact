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


## Whether the throwable is up. Such a player takes the whole script turn, so that [method filter_command] is over every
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


## Over the tick's command, before the arsenal reads it: on the server and in the client's prediction alike.
static func filter_command(player, cmd: GSWeaponCommand, tick: int) -> void:
	if player.nade_latch:
		# It left the hand with the trigger still down: that press must not pull the next pin.
		if cmd.is_pressed(GSWeaponCommand.BUTTON_ATTACK):
			cmd.set_button(GSWeaponCommand.BUTTON_ATTACK, false)
		else:
			player.nade_latch = false
		return
	var since := pin_tick(player)
	if since < 0:
		# The throw before is still cooling: the arsenal would pull this pin and then refuse the release, which puts it back.
		if cmd.is_pressed(GSWeaponCommand.BUTTON_ATTACK) and player.arsenal != null and is_pinned(player.arsenal.current_def()) \
				and tick < int(player.arsenal.get(&"_next_use_tick")):
			cmd.set_button(GSWeaponCommand.BUTTON_ATTACK, false)
		return
	# A frozen arsenal reads nothing, so the release would be lost and the grenade stuck live: the freeze makes it safe.
	if player.arsenal.disabled or player.arsenal.get(&"holds_fire"):
		player.arsenal.set(&"_charge_started", -1)
		return
	cmd.slot = 0
	cmd.set_button(GSWeaponCommand.BUTTON_NEXT, false)
	cmd.set_button(GSWeaponCommand.BUTTON_PREVIOUS, false)
	cmd.set_button(GSWeaponCommand.BUTTON_LAST, false)
	cmd.set_button(GSWeaponCommand.BUTTON_DROP, false)
	var def: GSWeaponDef = player.arsenal.current_def()
	if tick - since >= player.arsenal.ticks_for(def, def.charge_ticks):
		player.nade_latch = cmd.is_pressed(GSWeaponCommand.BUTTON_ATTACK)
		cmd.set_button(GSWeaponCommand.BUTTON_ATTACK, false)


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

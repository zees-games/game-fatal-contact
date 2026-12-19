extends Node

## A dropped weapon is taken with one press of the use key in every mode (FFA, TDM, siege, KotH, CTF, gun game, CP): a
## kill in front of the player leaves the victim's gun, the player looks at it and taps E once. Four cases each: an empty
## slot takes it, a different gun in the slot is swapped for it, the same gun already carried takes its rounds, and the same
## gun with no room for its rounds (FFA, where every body drops the gun everybody carries) is taken itself.
## Run: [code]./game.sh test headless_pickup_modes[/code]

const FcGame := preload("../game/fc_game.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcModes := preload("../game/fc_modes.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcTestToys := preload("fc_test_toys.gd")
const FcPlayer := preload("../game/fc_player.gd")
const Wiring := preload("../game/fc_weapon_drop_wiring.gd")

const TICK_RATE := 64
## How far in front of the taker the victim dies, metres.
const AHEAD := 1.6

var _checks := 0
var _failed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _command(use: bool, aim: Vector3) -> GSWeaponCommand:
	var c := GSWeaponCommand.new()
	c.set_button(GSWeaponCommand.BUTTON_USE, use)
	c.pitch = rad_to_deg(asin(clampf(aim.y, -1.0, 1.0)))
	c.yaw = rad_to_deg(atan2(-aim.x, -aim.z))
	return c


func _step(game: FcGame, ids: Array, use_id: int, use: bool, aim: Vector3, ticks: int) -> void:
	for _k in ticks:
		var input := {}
		for id: int in ids:
			var fps := GSFpsCommand.new()
			if id == use_id:
				fps.yaw = rad_to_deg(atan2(-aim.x, -aim.z))
				fps.pitch = rad_to_deg(asin(clampf(aim.y, -1.0, 1.0)))
			input[id] = [fps, _command(use and id == use_id, aim if id == use_id else Vector3.FORWARD)]
		game.tick(input)
		await get_tree().physics_frame


func _run() -> void:
	for mode: FcMode in FcModes.all():
		await _mode_case(mode)
	print("pickup_modes: %d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _mode_case(mode: FcMode) -> void:
	var game := FcGame.new()
	game.name = "G_%s" % mode.id
	game.tick_rate = TICK_RATE
	game.headless = true
	game.register_service = false
	game.mode = mode
	add_child(game)
	var ready := game.setup(FcTestToys.give(FcMap.dm_atrium()))
	_check(ready.ok, "%s: a game sets up" % mode.id, str(ready.error))
	if not ready.ok:
		game.queue_free()
		return
	game.start(0)
	# The round's countdown would hold everyone unarmed (no gun to drop) and its end starts a round that clears the floor: not under test here.
	if game.match_node != null and game.match_node.rules != null:
		game.match_node.rules.freeze_during_countdown = false
		game.match_node.rules.countdown_sec = 100000.0
	var _a := game.add_player(21, "A")
	var _b := game.add_player(22, "B")
	game.tick({})
	# Let the world settle before the first drop: a gun dropped on the first tick could fall through the floor.
	await _step(game, [21, 22], 0, false, Vector3.FORWARD, TICK_RATE)
	var drops: GSWeaponDrops = game.weapon_drops
	if not game.weapon_drops_allowed():
		print("  %s: weapon drops are off in this mode (sv_weapon_drop / gun game), nothing to pick up" % mode.id)
		game.queue_free()
		await get_tree().physics_frame
		return
	_check(drops != null, "%s: the server builds the weapon layer" % mode.id)
	var taker := game.player_for(21)
	var victim := game.player_for(22)
	for case: String in ["take", "swap", "ammo", "full"]:
		await _pickup_case(game, mode, case, taker, victim, drops)
	game.queue_free()
	await get_tree().physics_frame


func _pickup_case(game: FcGame, mode: FcMode, case: String, taker: FcPlayer, victim: FcPlayer, drops: GSWeaponDrops) -> void:
	drops.clear()
	# A press still pending from the last case (the use retry) would take this case's gun on its own.
	game.use_retry.clear()
	var cat: GSWeaponCatalogue = taker.arsenal.catalogue
	var slot := AwWeaponIds.SLOT_SIDEARM
	var ids: Array = cat.ids_in_slot(slot)
	_check(ids.size() >= 2, "%s %s: two sidearms to drop and swap" % [mode.id, case], str(ids))
	if ids.size() < 2:
		return
	var dropped: StringName = ids[0]
	var other: StringName = ids[1]
	_arm(case, taker, victim, dropped, other)
	var y: float = taker.controller.state.position.y
	taker.controller.state.position = Vector3(0.0, y, 0.0)
	victim.controller.state.position = Vector3(0.0, y, -AHEAD)
	Wiring.drop_for_death(game, victim)
	_check(drops.count() == 1, "%s %s: the kill leaves the gun lying" % [mode.id, case], "%d drops; victim alive %s slot %d carries %s disabled %s" % [
		drops.count(), victim.is_alive(), victim.arsenal.current_slot(), victim.arsenal.carries(dropped), victim.arsenal.disabled])
	if drops.count() != 1:
		return
	# Nobody near it while it falls and its pickup delay runs out (auto pickup would take it), and both inside the walls:
	# a player parked off the map falls until the void kills them, and a dead victim has no gun to drop next case.
	victim.controller.state.position = Vector3(6.0, y, 6.0)
	taker.controller.state.position = Vector3(-6.0, y, 6.0)
	await _step(game, [21, 22], 0, false, Vector3.FORWARD, TICK_RATE * 2)
	_check(drops.count() == 1, "%s %s: the gun still lies there after it settles" % [mode.id, case], str(drops.count()))
	if drops.count() != 1:
		return
	var drop_id: int = drops.get("_entries").keys()[0]
	var body: Node3D = drops.get("_entries")[drop_id]["body"]
	taker.controller.state.position = Vector3(0.0, y, 0.0)
	# The spawn height is above the floor: land first, as a player walking up to it would.
	await _step(game, [21, 22], 0, false, Vector3.FORWARD, TICK_RATE)
	# Lay the gun on the floor in front of the taker: where a thrown gun rolls to is the drop layer's business, not this suite's.
	drops.mirror_settled(drop_id, Transform3D(Basis(), taker.controller.state.position + Vector3(0.0, 0.1, -AHEAD)))
	if case == "full":
		# Spent rounds, so the drop's full magazine is worth taking (the settle may have reloaded it).
		taker.arsenal.weapons_in(slot)[0].magazine = 1
	var aim: Vector3 = (body.global_position - taker.muzzle_position()).normalized()
	var team: int = game.team_of(21) if not game.teams().is_empty() else 0
	var info := drops.prompt_for(taker.arsenal, taker.muzzle_position(), aim, game.weapon_drop_class_of(21), team)
	var entry: Dictionary = drops.get("_entries").get(drop_id, {})
	var detail := "prompt %s team %d teams %d mode team_count %d body %s muzzle %s taker %s delay %s" % [info, team,
		game.teams().size(), mode.team_count, body.global_position, taker.muzzle_position(), taker.controller.state.position,
		entry.get("delay", "gone")]
	_check(not info.is_empty(), "%s %s: looking at it offers it" % [mode.id, case], detail)
	var mag_before: int = taker.arsenal.weapons_in(slot)[0].magazine if case in ["ammo", "full"] and not taker.arsenal.weapons_in(slot).is_empty() else 0
	var reserve_before: int = _reserve(taker, cat, dropped)
	await _step(game, [21, 22], 21, true, aim, 1)
	await _step(game, [21, 22], 21, false, aim, 4)
	match case:
		"take":
			_check(taker.arsenal.carries(dropped) and drops.count() == 0, "%s take: one tap takes it into the empty slot" % mode.id, detail)
		"swap":
			_check(taker.arsenal.carries(dropped) and not taker.arsenal.carries(other), "%s swap: one tap swaps the gun in the slot for it" % mode.id, detail)
		"ammo":
			var got: bool = _reserve(taker, cat, dropped) > reserve_before or (not taker.arsenal.weapons_in(slot).is_empty() and taker.arsenal.weapons_in(slot)[0].magazine > mag_before)
			_check(got, "%s ammo: one tap on the gun already carried takes its rounds" % mode.id, detail)
		"full":
			var shown: Dictionary = Wiring.as_tapped(info)
			_check(shown.get("mode", "") == "swap" and not bool(shown.get("hold", false)), "%s full: the prompt reads a plain Replace" % mode.id, str(shown))
			var mag_now: int = taker.arsenal.weapons_in(slot)[0].magazine if not taker.arsenal.weapons_in(slot).is_empty() else -1
			var left: int = int(drops.get("_entries")[drop_id]["state"].get("magazine", -1)) if drops.get("_entries").has(drop_id) else -1
			_check(taker.arsenal.carries(dropped) and mag_now == int(info.get("magazine", -2)) and left == mag_before,
				"%s full: one tap takes the gun itself (its magazine in hand, the spent one on the floor)" % mode.id,
				"%s mag %d -> %d, floor %d" % [detail, mag_before, mag_now, left])


## The victim carries [param dropped]; the taker's sidearm slot is set up for [param case].
func _arm(case: String, taker: FcPlayer, victim: FcPlayer, dropped: StringName, other: StringName) -> void:
	var cat: GSWeaponCatalogue = taker.arsenal.catalogue
	var slot := AwWeaponIds.SLOT_SIDEARM
	victim.arsenal.clear()
	var _v := victim.arsenal.give(dropped)
	var _e := victim.arsenal.equip(slot)
	taker.give_default_loadout()
	while taker.arsenal.has_slot(slot):
		var _t := taker.arsenal.take(slot)
	match case:
		"swap":
			var _g := taker.arsenal.give(other)
		"ammo":
			var _g := taker.arsenal.give(dropped)
			for w in taker.arsenal.weapons_in(slot):
				w.magazine = 1
			var ammo: GSWeaponAmmo = taker.arsenal.ammo()
			var pool: StringName = cat.get_def(dropped).ammo_type
			if ammo != null and pool != &"":
				var _s := ammo.take(pool, ammo.count(pool))
		"full":
			var _g := taker.arsenal.give(dropped)
			for w in taker.arsenal.weapons_in(slot):
				w.magazine = 1
			var ammo: GSWeaponAmmo = taker.arsenal.ammo()
			var pool: StringName = cat.get_def(dropped).ammo_type
			if ammo != null and pool != &"":
				if ammo.cap(pool) <= 0:
					ammo.set_cap(pool, 60)
				ammo.set_count(pool, ammo.cap(pool))


func _reserve(player: Object, cat: GSWeaponCatalogue, id: StringName) -> int:
	var ammo: GSWeaponAmmo = player.arsenal.ammo()
	var pool: StringName = cat.get_def(id).ammo_type
	return ammo.count(pool) if ammo != null and pool != &"" else 0

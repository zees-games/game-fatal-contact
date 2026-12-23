extends Node

const FcGame := preload("../game/fc_game.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcTestToys := preload("fc_test_toys.gd")
const FcMode := preload("../game/fc_mode.gd")

## The use key still takes a weapon off the floor after the world is rebuilt under the player (a tick re-tier when the
## bot count crosses a tier calls change_map(game.map); the owner could pick nothing up until a real map change).

const TICK_RATE := 64
const EXPECTED_CHECKS := 10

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


func _press(down: bool) -> GSWeaponCommand:
	var c := GSWeaponCommand.new()
	c.set_button(GSWeaponCommand.BUTTON_USE, down)
	return c


func _step(game: FcGame, down: bool, ticks: int) -> void:
	for _k in ticks:
		game.tick({21: [GSFpsCommand.new(), _press(down)]})
		await get_tree().physics_frame


## Lays a weapon other than the one in hand in front of player 21 and taps E on it; whether it was taken and is in hand, the secondary having been out.
func _tap_takes(game: FcGame, player: FcPlayer, state: Dictionary, other: StringName, hold_sec: float) -> bool:
	var drops: GSWeaponDrops = game.weapon_drops
	drops.clear()
	drops.rules.pickup_delay = 0.0
	player.give_default_loadout()
	var _out := player.arsenal.equip(AwWeaponIds.SLOT_SECONDARY)
	_check(player.arsenal.current_slot() == AwWeaponIds.SLOT_SECONDARY, "the secondary is out before the press")
	var st := state.duplicate()
	st["id"] = other
	var lying := drops.spawn(st, player.muzzle_position() + player.aim_direction() * 1.0, Vector3.ZERO, 22)
	print("  count=", drops.count(), " prompt=", drops.prompt_for(player.arsenal, player.muzzle_position(), player.aim_direction(), game.weapon_drop_class_of(21)))
	await _step(game, false, 3)
	await _step(game, true, int(hold_sec * TICK_RATE) + 8)
	await _step(game, false, 3)
	return not drops.has_drop(lying) and player.arsenal.current().id() == other


func _run() -> void:
	var game := FcGame.new()
	game.name = "G"
	game.tick_rate = TICK_RATE
	game.headless = true
	game.register_service = false
	game.mode = FcMode.team_deathmatch()
	add_child(game)
	var ready := game.setup(FcTestToys.give(FcMap.dm_atrium()))
	_check(ready.ok, "a game sets up", str(ready.error))
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.start(0)
	var _a := game.add_player(21, "A")
	game.tick({})
	var player := game.player_for(21)
	player.give_default_loadout()
	var held_def: StringName = player.arsenal.current().id()
	var other := &""
	for cid in player.arsenal.catalogue.ids_in_slot(AwWeaponIds.SLOT_PRIMARY):
		if cid != held_def:
			other = cid
			break
	print("held=", held_def, " other=", other)
	game.weapon_drop_rules.pickup_delay = 0.0
	game.weapon_drop_rules.key_hold = 0.0
	for _k in 3:
		var dc := GSWeaponCommand.new()
		dc.set_button(GSWeaponCommand.BUTTON_DROP, true)
		game.tick({21: [GSFpsCommand.new(), dc]})
		await get_tree().physics_frame
	game.tick({21: [GSFpsCommand.new(), GSWeaponCommand.new()]})
	var snaps := game.weapon_drops.snapshot()
	print("dropped=", snaps.size())
	var state: Dictionary = (snaps[0] as Dictionary)["state"] if not snaps.is_empty() else {"id": other}
	var hold_sec: float = game.weapon_drop_rules.hold_time
	_check(await _tap_takes(game, player, state, other, hold_sec), "before any rebuild a press takes the weapon into the hand")
	# A hold half done when the world is rebuilt.
	# A client mirrors the server's layer through the bridge's events (dropped -> WEAPON_DROP, removed -> WEAPON_GONE).
	# A drop lying when the world is rebuilt must be told gone, or the client keeps a prompt for a weapon the server no longer has.
	game.weapon_drops.clear()
	var mirror := GSWeaponDrops.new()
	mirror.is_authority = false
	game.add_child(mirror)
	game.weapon_drops.dropped.connect(func(i: int, st: Dictionary, at: Transform3D, v: Vector3, _o: int) -> void: mirror.mirror_drop(i, st, at, v))
	game.weapon_drops.removed.connect(func(i: int, _t: int) -> void: mirror.mirror_removed(i))
	var _lay := game.weapon_drops.spawn(state, player.muzzle_position() + player.aim_direction() * 1.0, Vector3.ZERO, 22)
	var mirrored := mirror.count()
	var res := game.change_map(game.map)
	_check(res.ok, "the same map is rebuilt", str(res))
	game.tick({})
	player = game.player_for(21)
	player.give_default_loadout()
	game.tick({})
	_check(game.weapon_drops != null, "the rebuilt game has a drop layer")
	_check(mirrored == 1 and mirror.count() == 0, "a client's mirror of a drop lying at the rebuild is told it is gone", "%d -> %d" % [mirrored, mirror.count()])
	_check(await _tap_takes(game, player, state, other, hold_sec), "after the rebuild a press takes the weapon into the hand")
	var res2 := game.change_map(game.map)
	game.tick({})
	player = game.player_for(21)
	player.give_default_loadout()
	_check(res2.ok and await _tap_takes(game, player, state, other, hold_sec), "and after a second rebuild, into the hand")
	print("%d checks, %d failed" % [_checks, _failed])
	game.queue_free()
	get_tree().quit(1 if _failed > 0 or _checks != EXPECTED_CHECKS else 0)

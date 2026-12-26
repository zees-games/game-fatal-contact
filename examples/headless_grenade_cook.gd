extends Node
## A grenade with its pin out, through [method FcGame.tick]: cooked in the hand, dropped live, frozen, the drop key held,
## and a pin pulled inside the cooldown.

const FcGrenadeCook := preload("../game/fc_grenade_cook.gd")

const FcGame := preload("../game/fc_game.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const Wiring := preload("../game/fc_weapon_drop_wiring.gd")
const TICK_RATE := 64
const ME := 41
const EXPECTED_CHECKS := 12

var _checks := 0
var _failed := 0
var _game: FcGame


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _step(buttons: Array, ticks: int) -> void:
	for _k in ticks:
		var c := GSWeaponCommand.new()
		c.pitch = 0.6
		for b: int in buttons:
			c.set_button(b, true)
		_game.tick({ME: [GSFpsCommand.new(), c]})
		await get_tree().physics_frame


## Alive again with a fresh frag in hand and nothing in the air or on the floor.
func _ready_hands() -> FcPlayer:
	var player: FcPlayer = _game.player_for(ME)
	player.spawn(Transform3D(Basis(), Vector3(0.0, 1.0, 0.0)), _game.team_of(ME))
	await _step([], 2)
	var _given := player.arsenal.give(&"frag")
	var slot := player.arsenal.catalogue.get_def(&"frag").slot
	player.hold(slot)
	await _step([], TICK_RATE * 2)
	# Exactly one in hand: what is left over from the check before is taken away.
	var def := player.arsenal.current_def()
	if def != null and def.uses_ammo() and player.arsenal.ammo().count(def.ammo_type) > def.cost_per_use:
		var _spare := player.arsenal.ammo().take(def.ammo_type, player.arsenal.ammo().count(def.ammo_type) - def.cost_per_use)
	return player


func _run() -> void:
	_game = FcGame.new()
	_game.name = "G"
	_game.tick_rate = TICK_RATE
	_game.headless = true
	_game.register_service = false
	_game.mode = FcMode.team_deathmatch()
	add_child(_game)
	_check(_game.setup(FcMap.dm_atrium()).ok, "a game sets up")
	_game.start(0)
	_game.match_node.rules.warmup_sec = 0.0
	# Respawn at once is the default, and the holder's death is what is read.
	_game.config.respawn_delay_sec = -1.0
	_game.match_node.rules.respawn_delay_sec = _game.mode.rules.respawn_delay_sec
	var _a := _game.add_player(ME, "A")
	# Play has to be live, warmup refuses all damage: that wants somebody on the other side.
	var _b := _game.add_player(ME + 1, "B")
	_game.tick({})
	var attack := [GSWeaponCommand.BUTTON_ATTACK]
	var thrown: Array[int] = []
	var went_off: Array[int] = []
	_game.projectiles.detonated.connect(func(_at: Vector3, s: GSWeaponSpawn) -> void: went_off.append(s.tick))
	var player := await _ready_hands()
	var def := player.arsenal.current_def()
	_check(def != null and def.id == &"frag" and FcGrenadeCook.is_pinned(def), "a frag is in hand and has a pin")
	var fuse := player.arsenal.ticks_for(def, int(def.params[&"fuse_ticks"]))

	await _step(attack, 4)
	_check(FcGrenadeCook.pin_tick(player) >= 0, "holding fire pulls the pin")
	await _step(attack, fuse + 4)
	_check(went_off.size() == 1 and _game.combat.health_of(ME).health <= 0.0, "held past the fuse it goes off and kills the holder",
		"off %d, health %s" % [went_off.size(), _game.combat.health_of(ME).health])

	went_off.clear()
	player = await _ready_hands()
	await _step(attack, 4)
	var drops_before: int = _game.weapon_drops.count()
	Wiring.drop_for_death(_game, player)
	_check(_game.projectiles.describe()["live"] == 1, "dying with the pin out leaves a live grenade", str(_game.projectiles.describe()))
	_check(_game.weapon_drops.count() == drops_before, "and no empty grenade on the floor", "%d -> %d" % [drops_before, _game.weapon_drops.count()])
	player.arsenal.set(&"_charge_started", -1)
	await _step([], fuse + 4)
	_check(went_off.size() == 1, "which goes off on its own", str(went_off.size()))

	player = await _ready_hands()
	await _step(attack, 4)
	player.arsenal.disabled = true
	await _step(attack, 1)
	_check(FcGrenadeCook.pin_tick(player) < 0, "a freeze puts the pin back")
	player.arsenal.disabled = false

	player = await _ready_hands()
	await _step(attack, 4)
	drops_before = _game.weapon_drops.count()
	await _step([GSWeaponCommand.BUTTON_ATTACK, GSWeaponCommand.BUTTON_DROP], 8)
	_check(FcGrenadeCook.pin_tick(player) >= 0, "the drop key does not put a live grenade down")
	await _step([GSWeaponCommand.BUTTON_DROP], TICK_RATE)
	_check(_game.weapon_drops.count() == drops_before, "and held through the throw it drops nothing after",
		"%d -> %d" % [drops_before, _game.weapon_drops.count()])
	await _step([], fuse)

	player = await _ready_hands()
	var _two := player.arsenal.ammo().add(def.ammo_type, 2)
	await _step(attack, 4)
	await _step([], 2)
	var slot := def.slot
	player.hold(slot)
	await _step(attack, TICK_RATE * 2)
	_check(player.arsenal.current_def() != null and FcGrenadeCook.pin_tick(player) >= 0, "fire held through the cooldown pulls the next pin after it",
		"next use %s, tick %d" % [player.arsenal.get(&"_next_use_tick"), _game.current_tick()])
	var live: int = _game.projectiles.describe()["live"]
	await _step([], 4)
	_check(int(_game.projectiles.describe()["live"]) == live + 1, "and the release throws it", "%d -> %s" % [live, _game.projectiles.describe()["live"]])

	print("%d checks, %d failed (expected %d)" % [_checks, _failed, EXPECTED_CHECKS])
	get_tree().quit(0 if _failed == 0 and _checks == EXPECTED_CHECKS else 1)

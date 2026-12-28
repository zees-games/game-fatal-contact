## The kill race (fc-hitreg-2): two shooters drew the same living target, and the shot the server processed first killed it. The later shot, fired
## before that kill as its shooter saw the world, is traced against a target that was still alive at that view tick: it hits, takes no health (the
## target is dead), and the shooter's hit marker is confirmed. A shot that saw the corpse still misses it.
extends Node

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcPlayer := preload("../game/fc_player.gd")

const TICK_RATE := 64
const A := 960
const B := 961
const TARGET := 962
## How far behind the shooters draw the target, in ticks (about 94 ms at 64 Hz).
const LAG := 6

var _checks := 0
var _failed := 0
var _kills: Array[int] = []
var _confirms: Array = []


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_failed += 1
	print("  [%s] %s" % ["ok" if cond else "FAIL", what])


func _run() -> void:
	print("kill race: a shot fired before the kill, processed after it")
	var game := _setup_race()
	var spots := _stand(game)
	var t := game.current_tick()
	_first_kill(game, spots, t)
	_late_shots(game, spots, t)
	print("%d checks, %d failed" % [_checks, _failed])
	remove_child(game)
	game.queue_free()
	get_tree().quit(0 if _failed == 0 else 1)


func _setup_race() -> FcGame:
	var game := FcGame.new()
	game.name = "KillRace"
	game.tick_rate = TICK_RATE
	game.headless = true
	game.register_service = false
	game.mode = FcMode.free_for_all(25)
	add_child(game)
	var ready := game.setup(FcMap.dm_box())
	_ok(ready.ok, "Fatal Contact sets up")
	game.start(0)
	for id in [A, B, TARGET]:
		var _added := game.add_player(id, "Racer %d" % id)
	var rules := game.match_node.rules
	rules.warmup_sec = 0.0
	rules.countdown_sec = 0.0
	rules.min_players = 1
	rules.respawn_delay_sec = 30.0
	var guard := 0
	while not game.match_node.is_live() and guard < TICK_RATE * 20:
		game.tick({})
		guard += 1
	_ok(game.match_node.is_live(), "the match goes live")
	game.combat.config.shots_per_second = 1000.0
	game.combat.entity_killed.connect(func(id: int, _d: GSDamage) -> void: _kills.append(id))
	game.hit_confirmed.connect(func(attacker: int, victim: int, amount: float, _p: Vector3, _h: bool, lethal: bool) -> void:
		_confirms.append([attacker, victim, amount, lethal]))
	return game


## Everybody stands still, the target eight metres in front of both shooters, while the server records them.
func _stand(game: FcGame) -> Dictionary:
	var floor_y: float = game.player_for(A).controller.state.position.y
	var spots := {A: Vector3(-1.0, floor_y, 0.0), B: Vector3(1.0, floor_y, 0.0), TARGET: Vector3(0.0, floor_y, -8.0)}
	# Past the fresh spawn's protection first (the health window, the PROTECTED effect and gs-spawn's ledger, as
	# headless_bot_hitreg does): it refuses every hit as "invulnerable", which is the game's rule, not the race.
	for _k in range(game.match_node.spawn_protection_ticks() + 20):
		_hold(game, spots)
	var target := game.player_for(TARGET)
	_ok(target.is_alive() and not game.combat.health_of(TARGET).is_protected(game.current_tick()),
		"the target stands alive and out of its spawn protection")
	return spots


## A's command for tick T resolves first and kills; B's, fired on T-1, arrives in the same tick after it.
func _first_kill(game: FcGame, spots: Dictionary, t: int) -> void:
	var target := game.player_for(TARGET)
	var a_shot := _fire(game, A, t, float(t - LAG), spots[TARGET], 1000.0)
	_ok(not target.is_alive(), "A's shot kills the target")
	_ok(int(game._died_tick.get(TARGET, -1)) == t, "the death is stamped with A's command tick %d (got %s)" % [t, game._died_tick.get(TARGET)])
	_ok(_kills.size() == 1, "one kill so far (%d)" % _kills.size())
	_ok(_hit(a_shot) and _confirms.size() == 1 and bool(_confirms[0][3]), "A's hit is confirmed as the lethal one")
	_confirms.clear()

	var b_shot := _fire(game, B, t - 1, float(t - 1 - LAG), spots[TARGET], 30.0)
	_ok(_hit(b_shot), "B's shot, fired at T-1 seeing the target alive, still meets it")
	_ok(_refused(b_shot), "and the damage is refused: the target is already dead")
	_ok(_kills.size() == 1, "nobody is killed twice (%d kills)" % _kills.size())
	_ok(not target.is_alive(), "the target stays dead")
	_ok(_confirms.size() == 1 and int(_confirms[0][0]) == B and int(_confirms[0][1]) == TARGET,
		"B gets one hit confirmation for the target (%s)" % [_confirms])
	_ok(_confirms.size() == 1 and float(_confirms[0][2]) == 0.0 and not bool(_confirms[0][3]),
		"with no damage and not lethal")
	_ok(not target.hitboxes.enabled, "the corpse's hitboxes are off again after the trace")
	_ok(game._unlag_traded.is_empty(), "and nothing is left marked as traded")
	_confirms.clear()


func _late_shots(game: FcGame, spots: Dictionary, t: int) -> void:
	# A shot whose shooter already saw the corpse (view tick after the death) does not hit it.
	for _k in range(3):
		_hold(game, spots)
	var now := game.current_tick()
	var late := _fire(game, B, now, float(t + 1), spots[TARGET], 30.0)
	_ok(not _hit(late), "a shot that saw the target dead (view tick %d > death %d) misses it" % [t + 1, t])
	_ok(_confirms.is_empty(), "and confirms nothing")
	# Nor does an unrewound shot (a bot or a local player) at the present.
	var present := _fire(game, B, now, -1.0, spots[TARGET], 30.0)
	_ok(not _hit(present), "an unrewound shot at the corpse misses it")
	_ok(_confirms.is_empty() and _kills.size() == 1, "still one kill, no confirmations")
	# A traced hit outside a tick's shot loop (no shot resolving) is never traded.
	game._unlag_shooter = B
	var plain := _make_shot(game, B, now, spots[TARGET], 30.0)
	var _r := game.combat.resolve_shot(plain, float(t - LAG))
	_ok(not _hit(plain), "a rewind outside the shot loop does not raise the dead")


func _hold(game: FcGame, spots: Dictionary) -> void:
	for id in spots:
		var p := game.player_for(id)
		if p.is_alive():
			p.controller.state.position = spots[id]
			p.controller.state.velocity = Vector3.ZERO
	game.tick({})


func _make_shot(game: FcGame, attacker: int, tick: int, at: Vector3, damage: float) -> GSShot:
	var shot := GSShot.make(&"rifle", attacker, tick, 0)
	shot.origin = game.player_for(attacker).global_position + Vector3.UP * 1.5
	var aim: Vector3 = (at + Vector3.UP * 1.0) - shot.origin
	shot.pellets = [aim.normalized()] as Array[Vector3]
	shot.direction = aim.normalized()
	shot.damage = damage
	shot.damage_type = game.combat.damage_type(&"bullet")
	shot.max_range = 100.0
	return shot


## One shot through the tick's own per-shot step, at a chosen command tick and view tick. A view tick below 0
## is a command with no view lag (a bot or a local player): nothing is rewound.
func _fire(game: FcGame, attacker: int, fired_tick: int, view_tick: float, at: Vector3, damage: float) -> GSShot:
	var shot := _make_shot(game, attacker, fired_tick, at, damage)
	var pair: Array = [null, null, float(fired_tick) - view_tick, fired_tick] if view_tick >= 0.0 else []
	game._shot_turn.run(game, [shot], {attacker: pair})
	return shot


func _hit(shot: GSShot) -> bool:
	for d: GSDamage in shot.damages:
		if d.victim == TARGET:
			return true
	return false


func _refused(shot: GSShot) -> bool:
	for d: GSDamage in shot.damages:
		if d.victim == TARGET:
			return d.refusal == "victim is already dead" and d.amount == 0.0
	return false


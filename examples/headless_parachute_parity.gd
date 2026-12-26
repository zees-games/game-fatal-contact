extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcParachuteMode := preload("../game/fc_parachute_mode.gd")
const FcParachuteView := preload("../game/fc_parachute_view.gd")

## gs-sim's [code]GSSimParachute[/code] against FcParachuteMode's and FcParachuteView's scripts: the hand rule, the
## opening, the roster-turn hand back and the client's canopies answer the same for the same drawn cases.

const PLAYERS := 8
const CHECKS := 5


## Stands in for the client the view asks who is under a canopy.
class Crowd extends RefCounted:
	var list: Array[FcPlayer] = []

	func players() -> Array[FcPlayer]:
		return list


class Client extends RefCounted:
	var game: Crowd = Crowd.new()
	var player: FcPlayer = null


class Presentation extends Node:
	var client: Client = Client.new()


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the parachute in gs-sim answers as the script does")
	FcParachuteMode._native_asked = false
	var lib := FcParachuteMode.native()
	if lib == null:
		for _i in CHECKS:
			_check(true, "gs-sim lacks GSSimParachute: not compared")
		_report_sections(1, 1, 1, CHECKS)
		return
	var script: Dictionary = await _play(null)
	var native: Dictionary = await _play(lib)
	FcParachuteMode._native = lib
	for key: String in script:
		var a: Array = script[key]
		var b: Array = native[key]
		var first := -1
		for i in mini(a.size(), b.size()):
			if a[i] != b[i]:
				first = i
				break
		_check(not a.is_empty() and a.size() == b.size() and first == -1, "%s: %d cases the script's" % [key, a.size()],
				"" if first == -1 else "first differing %d: script %s, gs-sim %s" % [first, a[first], b[first]])
		var distinct := {}
		for row: Variant in a:
			distinct[row] = true
		print("  %s: %d different answers" % [key, distinct.size()])
	_report_sections(1, 1, 1, CHECKS)


func _play(lib: Object) -> Dictionary:
	FcParachuteMode._native = lib
	FcParachuteMode._native_asked = true
	var game := FcGame.new()
	game.name = "Arena_chute_%d" % int(lib != null)
	game.tick_rate = 66
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var _setup := game.setup(FcMap.by_id(&"dm_box"))
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	var players: Array[FcPlayer] = []
	for i in PLAYERS:
		var made := game.add_player(100 + i, "P%d" % i)
		if made.ok:
			players.append(made.value)
	game.start(0)
	game.tick({})
	await get_tree().physics_frame
	await get_tree().physics_frame
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var out := {"hands": [], "open": [], "open_all": [], "scripted": [], "view": []}
	_hands(players, rng, out["hands"])
	_opening(players, rng, out["open"])
	_open_all(game, players, rng, out["open_all"])
	_scripted(game, players, lib, out["scripted"])
	_view(players, rng, out["view"])
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return out


func _hands(players: Array[FcPlayer], rng: RandomNumberGenerator, out: Array) -> void:
	var chute_mode: int = players[0].chute.mode_id
	for n in 600:
		var p := players[n % PLAYERS]
		# The game asks the hand rule of wearers only, and so does gs-sim.
		p.chute_worn = true
		var state := p.controller.state
		var slots := [1, 2, 3, 4, 5]
		var cmd := GSWeaponCommand.new()
		cmd.slot = rng.randi_range(0, 5)
		cmd.buttons = rng.randi_range(0, 255)
		p.chute.held_before = slots.pick_random() if rng.randf() < 0.3 else 0
		p.chute.held_before = 0 if rng.randf() < 0.6 else 1 + rng.randi_range(0, 4)
		state.mode = chute_mode if rng.randf() < 0.6 else GSFpsState.Mode.AIR
		if rng.randf() < 0.5:
			var _took := p.arsenal.select(rng.randi_range(1, 5), 1000 + n * 200)
		var before := p.chute.held_before
		FcParachuteMode.filter_command(p, cmd)
		out.append([before, p.arsenal.current_slot(), cmd.slot, cmd.buttons, p.chute.held_before])


func _opening(players: Array[FcPlayer], rng: RandomNumberGenerator, out: Array) -> void:
	for n in 200:
		var p := players[n % PLAYERS]
		var state := p.controller.state
		var command := GSFpsCommand.new()
		command.buttons = GSFpsCommand.BUTTON_JUMP if rng.randf() < 0.7 else 0
		state.position = Vector3(rng.randf_range(-6.0, 6.0), rng.randf_range(0.0, 20.0), rng.randf_range(-6.0, 6.0))
		state.velocity = Vector3(0.0, rng.randf_range(-30.0, 2.0), 0.0)
		state.mode = GSFpsState.Mode.AIR if rng.randf() < 0.8 else GSFpsState.Mode.GROUND
		p.chute.update(p.controller.motor, state, command)
		out.append(state.mode)


func _open_all(game: FcGame, players: Array[FcPlayer], rng: RandomNumberGenerator, out: Array) -> void:
	for n in 60:
		var commands := {}
		for i in players.size():
			var p := players[i]
			p.chute_worn = i % 2 == 0
			var state := p.controller.state
			state.position = Vector3(rng.randf_range(-6.0, 6.0), rng.randf_range(0.0, 20.0), rng.randf_range(-6.0, 6.0))
			state.velocity = Vector3(0.0, rng.randf_range(-30.0, 2.0), 0.0)
			state.mode = GSFpsState.Mode.AIR
			var command := GSFpsCommand.new()
			command.buttons = GSFpsCommand.BUTTON_JUMP if rng.randf() < 0.7 else 0
			if rng.randf() < 0.9:
				commands[p.player_id] = [command, GSWeaponCommand.new()]
		var _delta := FcParachuteMode.open_all(game.chute_wearers, commands, 0.0)
		out.append(players.map(func(p: FcPlayer) -> int: return p.controller.state.mode))


func _scripted(game: FcGame, players: Array[FcPlayer], lib: Object, out: Array) -> void:
	var rule: PackedInt64Array = players[2].chute.native_rule
	# A subclass's chute has no native rule: it must be handed back to the script either way.
	players[2].chute.native_rule = PackedInt64Array()
	var owed: Variant = lib.call(&"scripted", game.chute_wearers) if lib != null else PackedInt64Array([players[2].player_id])
	out.append(Array(owed as PackedInt64Array))
	players[2].chute.native_rule = rule


func _view(players: Array[FcPlayer], rng: RandomNumberGenerator, out: Array) -> void:
	var chute_mode: int = players[0].chute.mode_id
	var presentation := Presentation.new()
	presentation.client.game.list.assign(players)
	presentation.client.player = players[0]
	add_child(presentation)
	var view := FcParachuteView.new()
	view.presentation = presentation
	add_child(view)
	for n in 40:
		for p in players:
			p.controller.state.mode = chute_mode if rng.randf() < 0.5 else GSFpsState.Mode.AIR
			p.controller.state.yaw = rng.randf_range(-180.0, 180.0)
			p.unsent = rng.randf() < 0.1
		view._scan()
		view._process(0.0)
		var under: Array = []
		for i in players.size():
			if view._open.has(players[i].get_instance_id()):
				under.append(i)
		var at := [] if view._own == null else [view._own.global_position.snappedf(0.001), snappedf(view._own.rotation.y, 0.001)]
		out.append([under, at])
	view.clear()
	remove_child(view)
	view.queue_free()
	remove_child(presentation)
	presentation.queue_free()

extends "headless_ctf.gd"

## Carrying a flag: one-handed items only (bots too), the drop key throws the flag ahead of the aim,
## the dropped flag flies and rests upright on the floor, the cvars, and the carry state on the wire.

const FcFlagCarry := preload("../game/fc_flag_carry.gd")
const FlagView := preload("../game/fc_flag_view.gd")
const FcBots := preload("../game/fc_bots.gd")

const SECTIONS_CARRY := 8
const CHECKS_CARRY := 55


func _run() -> void:
	print("game-fatal-contact headless ctf carry")
	print("")

	await _test_one_hand()
	await _test_drop_key()
	await _test_carry_cvars()
	await _test_carry_wire()
	await _test_bot_carrier()
	await _test_bot_roles()
	await _test_bot_personas()
	await _test_native_markers()

	_report_sections(_entered, _completed, SECTIONS_CARRY, CHECKS_CARRY)


## A command pair for [param id]: looking along its yaw, level, with [param fire] built by [param edit].
func _pair(game: FcGame, id: int, edit: Callable = Callable()) -> Array:
	var p := game.player_for(id)
	var move := GSFpsCommand.new()
	move.yaw = p.controller.state.yaw
	move.pitch = 0.0
	var fire := GSWeaponCommand.new()
	fire.yaw = move.yaw
	fire.pitch = move.pitch
	if edit.is_valid():
		edit.call(fire)
	return [move, fire]


func _ticks(game: FcGame, n: int, cmds: Callable = Callable()) -> void:
	for i in n:
		game.tick(cmds.call() if cmds.is_valid() else {})


## A game with team 1's first bot holding team 2's flag in an open spot, everyone else far away.
func _carrying(rules_edit: Callable = Callable()) -> Array:
	var game := _ctf_game(rules_edit)
	if game == null:
		return []
	var one := _team_ids(game, 1)
	for id in _team_ids(game, 2) + [one[1]]:
		_go(game, id, Vector3(900, 0, 900), 1)
	var thief: int = one[0]
	_go(game, thief, _stand_of(game, 2))
	_go(game, thief, Vector3(5, 0, 5), 2)
	return [game, thief]


func _test_one_hand() -> void:
	_section("ctf carry: one-handed items only")
	var got := _carrying()
	if got.is_empty():
		return
	var game: FcGame = got[0]
	var thief: int = got[1]
	var p := game.player_for(thief)
	_check(_flag(game, 2).carrier == str(thief) and p.flag_one_hand, "the carrier is marked one-handed")
	_ticks(game, TICK_RATE, func() -> Dictionary: return {thief: _pair(game, thief)})
	var allowed := FcFlagCarry.allowed_slots()
	_check(allowed.has(p.arsenal.current_slot()), "a two-handed gun in hand is put away for a one-handed item", str(p.arsenal.current_slot()))
	_ticks(game, TICK_RATE, func() -> Dictionary: return {thief: _pair(game, thief, func(f: GSWeaponCommand) -> void: f.slot = AwWeaponIds.SLOT_PRIMARY)})
	_check(allowed.has(p.arsenal.current_slot()), "the primary's key does nothing while carrying", str(p.arsenal.current_slot()))
	var seen := {}
	for i in 6:
		_ticks(game, 1, func() -> Dictionary: return {thief: _pair(game, thief, func(f: GSWeaponCommand) -> void: f.set_button(GSWeaponCommand.BUTTON_NEXT, true))})
		_ticks(game, TICK_RATE / 2, func() -> Dictionary: return {thief: _pair(game, thief)})
		seen[p.arsenal.current_slot()] = true
	var only_allowed := seen.keys().all(func(s: int) -> bool: return allowed.has(s))
	_check(only_allowed and seen.size() >= 2, "next weapon cycles through the one-handed items only", str(seen.keys()))
	_go(game, thief, _stand_of(game, 1))
	_check(not p.flag_one_hand, "a capture ends the rule")
	_ticks(game, TICK_RATE, func() -> Dictionary: return {thief: _pair(game, thief, func(f: GSWeaponCommand) -> void: f.slot = AwWeaponIds.SLOT_PRIMARY)})
	_check(p.arsenal.current_slot() == AwWeaponIds.SLOT_PRIMARY, "and the primary comes back", str(p.arsenal.current_slot()))
	await _free(game)
	_done()


func _test_drop_key() -> void:
	_section("ctf carry: the drop key throws the flag ahead")
	var got := _carrying()
	if got.is_empty():
		return
	var game: FcGame = got[0]
	var thief: int = got[1]
	var p := game.player_for(thief)
	_ticks(game, TICK_RATE, func() -> Dictionary: return {thief: _pair(game, thief)})
	var slot := p.arsenal.current_slot()
	var drops := game.weapon_drops.count() if game.weapon_drops != null else 0
	var feet := p.controller.state.position
	var aim := p.aim_direction()
	aim.y = 0.0
	aim = aim.normalized()
	game.tick({thief: _pair(game, thief, func(f: GSWeaponCommand) -> void: f.set_button(GSWeaponCommand.BUTTON_DROP, true))})
	var flag := _flag(game, 2)
	_check(flag.state == GSObjectiveFlag.State.DROPPED, "the drop key drops the flag", str(flag.state))
	_check((flag.at - feet).dot(aim) > 0.4, "ahead of where the carrier aims", str(flag.at - feet))
	_check(p.arsenal.current_slot() == slot and (game.weapon_drops == null or game.weapon_drops.count() == drops), "and the weapon stays in hand")
	_check(FcFlagCarry.flying(game, 2), "the flag is in flight")
	_check(not p.flag_one_hand, "the rule ends with the flag")
	var heights: Array[float] = []
	for i in TICK_RATE * 3:
		game.tick({thief: _pair(game, thief)})
		heights.append(flag.at.y)
		if not FcFlagCarry.flying(game, 2):
			break
	_check(not FcFlagCarry.flying(game, 2), "it comes to rest", str(game.objectives.flag_motion))
	_check(absf(flag.at.y - feet.y) < 0.1, "on the floor", "%.2f against %.2f" % [flag.at.y, feet.y])
	var flat := Vector3(flag.at.x - feet.x, 0.0, flag.at.z - feet.z)
	_check(flat.dot(aim) > FcFlagCarry.REACH, "having slid on past the hand", str(flat))
	_check(flag.state == GSObjectiveFlag.State.DROPPED, "the dropper does not take it straight back", str(flag.carrier))
	await _free(game)
	_done()


func _test_carry_cvars() -> void:
	_section("ctf carry: the settings")
	var cv := FcModule.FLAG_CARRY_CVARS
	_check(cv.has("fc_ctf_one_hand") and cv.has("fc_ctf_drop_key") and cv.has("fc_ctf_drop_speed") and cv.has("fc_ctf_flag_physics"),
		"one-hand, drop key, drop speed and flag physics are cvars")
	_check(FcFlagCarry.one_hand and FcFlagCarry.drop_key and FcFlagCarry.physics and FcFlagCarry.drop_speed == 4.0, "on by default, 4 m/s")

	FcFlagCarry.set_setting("physics", "0")
	var got := _carrying()
	if got.is_empty():
		FcFlagCarry.set_setting("physics", "1")
		return
	var game: FcGame = got[0]
	var thief: int = got[1]
	var feet := game.player_for(thief).controller.state.position
	game.tick({thief: _pair(game, thief, func(f: GSWeaponCommand) -> void: f.set_button(GSWeaponCommand.BUTTON_DROP, true))})
	var flag := _flag(game, 2)
	_check(flag.state == GSObjectiveFlag.State.DROPPED and not FcFlagCarry.flying(game, 2), "physics off: the flag drops without flying")
	_check(absf(flag.at.y - feet.y) < 0.1, "straight onto the floor", "%.2f against %.2f" % [flag.at.y, feet.y])
	FcFlagCarry.set_setting("physics", "1")
	await _free(game)

	FcFlagCarry.set_setting("drop_key", "0")
	FcFlagCarry.set_setting("one_hand", "0")
	got = _carrying()
	if got.is_empty():
		FcFlagCarry.set_setting("drop_key", "1")
		FcFlagCarry.set_setting("one_hand", "1")
		return
	game = got[0]
	thief = got[1]
	var p := game.player_for(thief)
	_check(not p.flag_one_hand, "one-hand off: the carrier keeps any gun")
	_ticks(game, TICK_RATE, func() -> Dictionary: return {thief: _pair(game, thief, func(f: GSWeaponCommand) -> void: f.slot = AwWeaponIds.SLOT_PRIMARY)})
	_check(p.arsenal.current_slot() == AwWeaponIds.SLOT_PRIMARY, "even the primary", str(p.arsenal.current_slot()))
	game.tick({thief: _pair(game, thief, func(f: GSWeaponCommand) -> void: f.set_button(GSWeaponCommand.BUTTON_DROP, true))})
	_check(_flag(game, 2).carrier == str(thief), "drop key off: the key does not drop the flag")
	FcFlagCarry.set_setting("drop_key", "1")
	FcFlagCarry.set_setting("one_hand", "1")
	await _free(game)
	_done()


func _test_carry_wire() -> void:
	_section("ctf carry: a client learns the rule and the flight")
	var got := _carrying()
	if got.is_empty():
		return
	var server: FcGame = got[0]
	var thief: int = got[1]
	server.tick({thief: _pair(server, thief, func(f: GSWeaponCommand) -> void: f.set_button(GSWeaponCommand.BUTTON_DROP, true))})
	var wire: Dictionary = JSON.parse_string(server.objectives.ctf_wire_text(server.current_tick(), true))
	_check(wire.has("fc") and int(wire["fc"]["oh"]) == 1, "the wire carries the one-hand rule", str(wire.get("fc")))
	_check((wire["fc"]["mv"] as Array).has(2.0) or (wire["fc"]["mv"] as Array).has(2), "and which flag flies")
	var client := FcGame.new()
	client.name = "CarryClient"
	client.tick_rate = TICK_RATE
	client.headless = true
	client.register_service = false
	client.is_authority = false
	client.mode = FcMode.capture_the_flag(3)
	add_child(client)
	var ready := client.setup(FcMap.dm_atrium())
	if not _check(ready.ok, "a client game sets up", str(ready.error)):
		await _free(server)
		return
	client.objectives.apply_ctf_text(JSON.stringify(wire))
	_check(FcFlagCarry.flying(client, 2), "the client knows the flag is in flight")
	_check(FcFlagCarry.try_drop(client, thief, server.player_for(thief)) == false, "and never drops a flag itself")
	await _free(client)
	await _free(server)
	_done()


func _test_bot_carrier() -> void:
	_section("ctf carry: a bot carrier is one-handed too")
	var got := _carrying()
	if got.is_empty():
		return
	var game: FcGame = got[0]
	var thief: int = got[1]
	var bot := game.player_for(thief)
	var mind := FcBots.Mind.new()
	var slots := {}
	for i in TICK_RATE * 3:
		if _flag(game, 2).carrier != str(thief):
			break
		var cmd: Array = FcBots.think(game, bot, mind, game.current_tick() + 1, float(TICK_RATE))
		game.tick({thief: cmd})
		if i > TICK_RATE:
			slots[bot.arsenal.current_slot()] = true
	var allowed := FcFlagCarry.allowed_slots()
	_check(not slots.is_empty() and slots.keys().all(func(s: int) -> bool: return allowed.has(s)),
		"a thinking bot holding the flag only ever holds one-handed items", str(slots.keys()))
	_check(_flag(game, 2).carrier == str(thief), "and still carries it", str(_flag(game, 2).state))
	await _free(game)
	_done()


func _test_bot_roles() -> void:
	_section("ctf carry: thinking bots know the flags and take team jobs")
	var got := _carrying()
	if got.is_empty():
		return
	var game: FcGame = got[0]
	var thief: int = got[1]
	# The shares alone decide here; _test_bot_personas has the leans.
	FcBots.personas_mode = FcBots.PERSONAS_OFF
	var minds := {}
	for id in game.player_ids():
		minds[id] = FcBots.Mind.new()
	for i in TICK_RATE:
		var cmds := {}
		for id: int in minds:
			cmds[id] = FcBots.think(game, game.player_for(id), minds[id], game.current_tick() + 1, float(TICK_RATE))
		game.tick(cmds)
	var objective := FcBots.world_for(game).objective
	_check(objective != null and objective.active and objective.has_flag(1) and objective.has_flag(2), "the bots' world holds both flags")
	if objective == null:
		await _free(game)
		return
	_check(objective.carrier_of(2) == thief and objective.state_of(2) == GSBotObjective.CARRIED, "and who carries one", str(objective.carrier_of(2)))
	_check(objective.capture_for(1).distance_to(_stand_of(game, 1)) < 0.01, "a carrier scores on its own stand", str(objective.capture_for(1)))
	var red := objective.roles_in(1)
	var blue := objective.roles_in(2)
	_check(red[GSBotObjective.ATTACK] == 1 and red[GSBotObjective.DEFEND] == 1, "two bots on a side: one attacks, one defends", str(red))
	_check(blue[GSBotObjective.ATTACK] == 1 and blue[GSBotObjective.DEFEND] == 1, "on both sides", str(blue))
	var goal: GSBotGoal = (minds[thief] as FcBots.Mind).brain.goal
	_check(goal.kind == &"capture" and goal.urgent, "the carrier's job is to run it home", "%s %s" % [goal.kind, goal.urgent])
	FcBots.forget(game, thief)
	_check(objective.role_of(thief) == GSBotObjective.ROAM, "a bot that left gives its job up")
	FcBots.personas_mode = ""
	await _free(game)
	_done()


func _test_bot_personas() -> void:
	_section("ctf carry: every bot is dealt its own character, and bot_personas off shares one")
	var game := _ctf_game()
	if game == null:
		return
	FcBots.personas_mode = ""
	var minds := {}
	for id in game.player_ids():
		minds[id] = FcBots.Mind.new()
	var think_all := func() -> void:
		for i in 3:
			var cmds := {}
			for id: int in minds:
				cmds[id] = FcBots.think(game, game.player_for(id), minds[id], game.current_tick() + 1, float(TICK_RATE))
			game.tick(cmds)
	think_all.call()
	var base := GSBotSettings.of(game)
	var ids := {}
	var own := true
	var no_faster := true
	var aims := {}
	for id: int in minds:
		var mind: FcBots.Mind = minds[id]
		if mind.persona == null or mind.settings == null or mind.brain.settings != mind.settings:
			own = false
			continue
		ids[mind.persona.id] = true
		aims[snappedf(mind.settings.profile.aim_error, 0.001)] = true
		no_faster = no_faster and mind.settings.profile.turn_rate <= base.profile.turn_rate
	_check(own, "each bot thinks with settings of its own")
	_check(ids.size() == minds.size(), "%d bots get %d different personas" % [minds.size(), ids.size()], str(ids.keys()))
	_check(aims.size() == minds.size(), "and aim differently", str(aims.keys()))
	_check(no_faster, "none turns faster than bot_turn_rate")
	var _hard := base.set_difficulty("hard")
	think_all.call()
	var first: FcBots.Mind = minds[minds.keys()[0]]
	_check(first.settings.profile.preset_name == "hard", "a bot_difficulty change reaches every persona", first.settings.profile.preset_name)
	FcBots.personas_mode = FcBots.PERSONAS_OFF
	think_all.call()
	_check(first.persona == null and first.brain.settings == base, "bot_personas off: the brain is made again on the shared settings")
	FcBots.personas_mode = ""
	await _free(game)
	_done()


## A view whose script draws its own markers.
class OwnMarks:
	extends FlagView
	var marked := 0

	func _mark(_team: int, _icon: Sprite3D, _dist: Label3D) -> void:
		marked += 1


func _test_native_markers() -> void:
	_section("ctf carry: gs-sim's flag markers match the script's")
	var got := _carrying()
	if got.is_empty():
		return
	var game: FcGame = got[0]
	var thief: int = got[1]
	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()
	var views: Array[FlagView] = [FlagView.new(), FlagView.new(), OwnMarks.new()]
	for view in views:
		view.game = game
		view.ctf = game.objectives.ctf
		view.set_process(false)
		add_child(view)
	var was := FlagView.native
	var diff := ""
	for f in 40:
		cam.look_at_from_position(Vector3(f * 0.4 - 8.0, 3.0, 9.0), Vector3.ZERO)
		if f == 30:
			game.ctf_view.see_through = false
		game.tick({thief: _pair(game, thief, func(c: GSWeaponCommand) -> void: c.set_button(GSWeaponCommand.BUTTON_DROP, f == 15))})
		FlagView.native = false
		views[0].refresh()
		FlagView.native = true
		views[1].refresh()
		views[2].refresh()
		for team: int in views[0]._views:
			var a := _marker_look(views[0], team)
			var b := _marker_look(views[1], team)
			if diff.is_empty() and a != b:
				diff = "frame %d flag %d: script %s, gs-sim %s" % [f, team, a, b]
	FlagView.native = was
	var has := GSSim.has(&"flag_view")
	_check((views[1]._markers != null) == has, "gs-sim places the stock view's markers (flag_view in the library: %s)" % has)
	_check(_flag(game, 2).state != GSObjectiveFlag.State.CARRIED, "the flag was carried, then dropped")
	_check(diff.is_empty() and views[0].drawn_count() == 2, "same place, pose, visibility and distance text every frame", diff)
	_check(views[2]._markers == null and views[2].get(&"marked") == 80, "a view that replaces _mark keeps its own with native on", str(views[2].get(&"marked")))
	for view in views:
		view.queue_free()
	cam.queue_free()
	await _free(game)
	_done()


func _marker_look(view: FlagView, team: int) -> Array:
	var root: Node3D = view._views[team]
	var parts: Array = view._parts[team]
	var icon := parts[1] as Sprite3D
	var dist := parts[2] as Label3D
	var at := root.global_transform
	return [at.origin.snappedf(0.001), at.basis.x.snappedf(0.001), at.basis.y.snappedf(0.001), (parts[0] as Node3D).visible, root.visible, icon.visible,
		icon.no_depth_test, dist.visible, dist.no_depth_test, dist.text]

extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcEffects := preload("../game/fc_effects.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerNet := preload("../game/fc_player_net.gd")
const FcRosterBots := preload("../game/fc_roster_bots.gd")
const FcBotSpacing := preload("../game/fc_bot_spacing.gd")

## Team deathmatch must spawn each side at its own spots; a free-for-all stays random.
## Every built-in dm_ map and every imported map that is linked: per team, many respawns, each landing on a
## spawn of that team's set (tagged by the map, else the documented split of the list into two halves).
const PLAYERS := 8
const ROUNDS := 12


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact team spawn")
	var ids: Array[StringName] = [&"dm_box", &"dm_atrium", &"dm_pit"]
	var extra: Array[StringName] = []
	for a in OS.get_cmdline_user_args():
		extra.append(StringName(a))
	if extra.is_empty():
		for id in ["crackhouse", "blackhawkdown", "dm-morpheus", "gg-woods", "dm-overwatch", "surf_ski_2"]:
			extra.append(StringName(id))
	for id in extra:
		if FcMap.by_id(id) == null:
			print("skip %s: not linked" % id)
		else:
			ids.append(id)
	for id in ids:
		_one(id)
	_ffa_is_random()
	_split_is_documented()
	_protection()
	_jump_gate()
	_bot_spacing()
	_report_sections(ids.size() + 5, ids.size() + 5, ids.size() + 5, ids.size() * 2 + 36)


func _game(map: FcMap, mode: FcMode, split := true) -> FcGame:
	var game := FcGame.new()
	game.team_spawn_split = split
	game.tick_rate = 64
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	game.mode = mode
	add_child(game)
	if not game.setup(map).ok:
		return null
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	return game


func _one(id: StringName) -> void:
	var map: FcMap = FcMap.by_id(id)
	var game := _game(map, FcMode.team_deathmatch())
	if game == null:
		_check(false, "%s sets up" % id)
		return
	for b in PLAYERS:
		var _a := game.add_player(b + 1, "P%d" % b, 1 + (b % 2))
	game.start(0)
	game.tick({})
	var sets := map.team_spawn_sets()
	var spots := {1: [], 2: []}
	for team in [1, 2]:
		for index in sets[team]:
			spots[team].append(map.spawns[index].origin)
	_check(not spots[1].is_empty() and not spots[2].is_empty(), "%s: both teams own spawns" % id, "%d / %d" % [spots[1].size(), spots[2].size()])
	var bad := 0
	var total := 0
	for r in ROUNDS:
		for b in PLAYERS:
			var _r := game.respawn_player(b + 1)
			var team := game.team_of(b + 1)
			var at: Vector3 = game.player_for(b + 1).controller.state.position
			var ok := false
			for p: Vector3 in spots.get(team, []):
				# A site whose column is blocked is seated on the floor below it (fc_spawn_site_settle): same X/Z, lower Y.
				var drop := p.y - at.y
				if Vector2(p.x - at.x, p.z - at.z).length() < 0.6 and drop > -0.6 and drop < 1.6:
					ok = true
					break
			total += 1
			if not ok:
				bad += 1
		game.tick({})
	print("MAP %s: tagged %d, red %d blue %d, off-team %d of %d" % [id, map.spawn_tags.size() - Array(map.spawn_tags).count(""), spots[1].size(), spots[2].size(), bad, total])
	_check(bad == 0, "%s: every spawn is in the player's team set" % id, "%d of %d off" % [bad, total])
	game.queue_free()


## FFA ignores teams: players land on both ends of dm_atrium.
func _ffa_is_random() -> void:
	var map: FcMap = FcMap.dm_atrium()
	var game := _game(map, FcMode.free_for_all())
	var seen := {}
	for b in PLAYERS:
		var _a := game.add_player(b + 1, "P%d" % b)
	game.start(0)
	game.tick({})
	for r in ROUNDS:
		for b in PLAYERS:
			var _r := game.respawn_player(b + 1)
			var at: Vector3 = game.player_for(b + 1).controller.state.position
			seen["red" if at.z < 0.0 else "blue"] = true
		game.tick({})
	_check(seen.size() == 2, "free-for-all uses both ends of dm_atrium", str(seen.keys()))
	game.queue_free()


## The fallback itself: a map with no sides is cut in two halves by position, both the same size, the
## red half holding one anchor; a map that tags both sides is left alone; `fc_team_spawn_split` 0 keeps one pool.
func _split_is_documented() -> void:
	var map: FcMap = FcMap.dm_box()
	for index in range(map.spawns.size()):
		map.spawn_tags[index] = ""
	var n := map.split_spawns_for_teams()
	var sets := map.team_spawn_sets()
	var red := Array(map.spawn_tags).count("red")
	var blue := Array(map.spawn_tags).count("blue")
	_check(n == map.spawns.size() and red == blue and red == map.spawns.size() / 2, "an untagged map splits into two equal halves", "%d red %d blue" % [red, blue])
	var centre_red := Vector3.ZERO
	var centre_blue := Vector3.ZERO
	for i in range(map.spawns.size()):
		if map.spawn_tag(i) == &"red":
			centre_red += map.spawns[i].origin / float(red)
		elif map.spawn_tag(i) == &"blue":
			centre_blue += map.spawns[i].origin / float(blue)
	_check(centre_red.distance_to(centre_blue) > 5.0, "and the halves sit apart", "%.1f m" % centre_red.distance_to(centre_blue))
	_check(map.split_spawns_for_teams() == map.spawns.size() or map.split_spawns_for_teams() == 0, "and running it again does no harm")
	var tagged: FcMap = FcMap.dm_atrium()
	var before := tagged.spawn_tags.duplicate()
	_check(tagged.split_spawns_for_teams() == 0 and tagged.spawn_tags == before, "a map that tags both sides keeps its tags")
	var off := _game(FcMap.dm_pit(), FcMode.team_deathmatch(), false)
	_check(off != null and Array(off.map.spawn_tags).count("") == off.map.spawns.size(), "with the split off both teams share one pool", str(off.map.spawn_tags) if off != null else "no game")
	if off != null:
		off.queue_free()


## Spawn protection: lasts the mode's seconds for the spawned player and no longer, the victim is the one protected
## and not the attacker, a shot or a move ends it when `spawn_protection_break` says so, and 0 seconds is none.
func _protection() -> void:
	var game := _game(FcMap.dm_atrium(), FcMode.team_deathmatch())
	game.match_node.rules.spawn_protection_sec = 1.0
	game.player_stack.refresh_spawn_rules()
	for b in 4:
		var _a := game.add_player(b + 1, "P%d" % b, 1 + (b % 2))
	game.start(0)
	game.tick({})
	var _r := game.respawn_player(1)
	var spawned := game.current_tick()
	var rate := game.tick_rate
	var first_hurt := -1
	var type := GSDamageType.make(&"generic")
	# Player 2 (the other side) shoots player 1 every tick; player 1 is hit back by 2 after both spawned.
	for step in range(rate * 4):
		var hit := GSDamage.make(2, 1, 0.01, type)
		hit.tick = game.current_tick()
		var done := game.combat.apply_damage(hit)
		if first_hurt < 0 and done.health_lost > 0.0:
			first_hurt = game.current_tick() - spawned
		game.tick({})
	_check(first_hurt >= rate - 2 and first_hurt <= rate + 3, "protection lasts spawn_protection_sec, no more and no less", "first hurt after %d ticks of %d" % [first_hurt, rate])
	_check(not game.player_for(1).health.is_protected(game.current_tick()) and not game.effects.has(FcEffects.PROTECTED, 1)
		and not game.player_stack.spawns.protection.is_protected("1", game.current_tick()), "and all three records have ended")
	# The attacker's own protection does not stop it hurting somebody unprotected.
	var _r2 := game.respawn_player(2)
	var hit2 := GSDamage.make(2, 1, 1.0, type)
	hit2.tick = game.current_tick()
	_check(game.combat.apply_damage(hit2).health_lost > 0.0, "a protected shooter still hurts an unprotected target")
	var hit3 := GSDamage.make(1, 2, 1.0, type)
	hit3.tick = game.current_tick()
	_check(game.combat.apply_damage(hit3).health_lost <= 0.0, "but the one just spawned is not hurt back")
	# Breaks.
	game.config.spawn_protection_break = 2
	var _r3 := game.respawn_player(3)
	_check(game.player_for(3).health.is_protected(game.current_tick()), "freshly spawned is protected")
	var walk := GSFpsCommand.new()
	walk.move = Vector2(0.0, 1.0)
	game.tick({3: [walk, GSWeaponCommand.new()]})
	_check(not game.player_for(3).health.is_protected(game.current_tick()) and not game.effects.has(FcEffects.PROTECTED, 3), "the first move ends it when the cvar says move")
	game.config.spawn_protection_break = 0
	var _r4 := game.respawn_player(3)
	game.tick({3: [walk, GSWeaponCommand.new()]})
	_check(game.player_for(3).health.is_protected(game.current_tick()), "and a move does not with the cvar at 0")
	game.config.spawn_protection_break = 1
	var _r5 := game.respawn_player(3)
	game.tick({3: [walk, GSWeaponCommand.new()]})
	_check(game.player_for(3).health.is_protected(game.current_tick()), "a move does not end it when the cvar says shot")
	var fire := GSWeaponCommand.new()
	fire.set_button(GSWeaponCommand.BUTTON_ATTACK, true)
	game.tick({3: [GSFpsCommand.new(), fire]})
	_check(not game.player_for(3).health.is_protected(game.current_tick()), "the first shot ends it when the cvar says shot")
	_check(not game.player_for(3).protected_view, "and the bubble goes with it")
	_protection_projectile(game)
	_protection_distance(game, walk)


## A launcher's shot is a spawn, not a hitscan shot: firing it ends protection and the bubble all the same (a bot that
## fights with rockets or grenades kept its bubble up while it shot).
func _protection_projectile(game: FcGame) -> void:
	game.config.spawn_protection_break = 1
	game.config.spawn_protection_move_feet = 0.0
	game.config.spawn_protection_sec = 10.0
	var _r := game.respawn_player(3)
	var p := game.player_for(3)
	var given := p.arsenal.give(&"launcher")
	var _held := p.arsenal.equip(FcPlayer.weapon_catalogue().get_def(&"launcher").slot)
	game.tick({})
	_check(given.ok and p.arsenal.current_def().id == &"launcher" and p.health.is_protected(game.current_tick()), "a protected player holds a launcher")
	var fire := GSWeaponCommand.new()
	fire.set_button(GSWeaponCommand.BUTTON_ATTACK, true)
	var ticks := 0
	while p.health.is_protected(game.current_tick()) and ticks < game.tick_rate * 3:
		game.tick({3: [GSFpsCommand.new(), fire]})
		ticks += 1
	_check(not p.health.is_protected(game.current_tick()) and not p.protected_view, "firing a launcher ends protection and the bubble", "still protected after %d ticks" % ticks)
	game.config.spawn_protection_move_feet = 2.0


## Spawn protection by distance walked, the bubble cvar and a 0.5 s window; frees [param game].
func _protection_distance(game: FcGame, walk: GSFpsCommand) -> void:
	var rate := game.tick_rate
	# Distance: with the shot/move bits off, travel past spawn_protection_move_feet (2 ft = 0.61 m) ends it.
	game.config.spawn_protection_break = 0
	_check(game.config.spawn_protection_move_feet == 2.0 and game.config.spawn_protection_bubble, "defaults: 2 feet, bubble on")
	game.config.spawn_protection_sec = 3.0
	var _r6 := game.respawn_player(3)
	game.tick({})
	_check(game.player_for(3).protected_view, "a protected player shows the bubble")
	var start := game.player_for(3).global_position
	var steps := 0
	while game.player_for(3).health.is_protected(game.current_tick()) and steps < rate * 2:
		game.tick({3: [walk, GSWeaponCommand.new()]})
		steps += 1
	var travelled := game.player_for(3).global_position.distance_to(start)
	_check(steps < rate and travelled >= 0.55 and travelled < 1.6, "walking ends protection after about two feet", "ended after %d ticks at %.2f m" % [steps, travelled])
	_check(not game.effects.has(FcEffects.PROTECTED, 3) and not game.player_stack.spawns.protection.is_protected("3", game.current_tick()), "in all three records")
	game.config.spawn_protection_move_feet = 0.0
	var _r7 := game.respawn_player(3)
	for _i in 40:
		game.tick({3: [walk, GSWeaponCommand.new()]})
	_check(game.player_for(3).health.is_protected(game.current_tick()), "feet 0 turns the distance check off")
	game.config.spawn_protection_bubble = false
	game.tick({3: [walk, GSWeaponCommand.new()]})
	_check(not game.player_for(3).protected_view, "bubble cvar off hides the bubble")
	game.config.spawn_protection_move_feet = 2.0
	game.config.spawn_protection_bubble = true
	game.config.spawn_protection_sec = 0.5
	game.match_node.rules.spawn_protection_sec = 0.5
	game.player_stack.refresh_spawn_rules()
	var _r8 := game.respawn_player(4)
	var half := 0
	while game.player_for(4).health.is_protected(game.current_tick()) and half < rate:
		game.tick({})
		half += 1
	_check(absi(half - rate / 2) <= 2, "0.5 s protection lasts half a second", "%d ticks of %d" % [half, rate])
	game.queue_free()


func _jump_gate() -> void:
	var Gate := preload("../game/fc_jump_gate.gd")
	var gate := Gate.new()
	var held := GSFpsCommand.new()
	held.set_button(GSFpsCommand.BUTTON_JUMP, true)
	gate.filter(held, true)
	var spawn_cmd := GSFpsCommand.new()
	spawn_cmd.set_button(GSFpsCommand.BUTTON_JUMP, true)
	gate.filter(spawn_cmd, false)
	_check(not spawn_cmd.is_pressed(GSFpsCommand.BUTTON_JUMP), "space still held on the first spawned frame does not jump")
	var again := GSFpsCommand.new()
	again.set_button(GSFpsCommand.BUTTON_JUMP, true)
	gate.filter(again, false)
	_check(not again.is_pressed(GSFpsCommand.BUTTON_JUMP), "nor while it stays held")
	var up := GSFpsCommand.new()
	gate.filter(up, false)
	var next := GSFpsCommand.new()
	next.set_button(GSFpsCommand.BUTTON_JUMP, true)
	gate.filter(next, false)
	_check(next.is_pressed(GSFpsCommand.BUTTON_JUMP), "after a release, jump works again")
	var off := Gate.new()
	var c := GSFpsCommand.new()
	c.set_button(GSFpsCommand.BUTTON_JUMP, true)
	off.filter(c, true, false)
	off.filter(c, false, false)
	_check(c.is_pressed(GSFpsCommand.BUTTON_JUMP), "with cl_respawn_jump_gate 0 nothing is swallowed")


## Team mates walking inside one another are steered apart; the brain's own command is left as it was.
func _bot_spacing() -> void:
	var game := _game(FcMap.by_id(&"dm_box"), FcMode.team_deathmatch())
	for b in 3:
		var _a := game.add_player(b + 1, "P%d" % b, 1 + (b % 2))
	game.start(0)
	for _i in game.tick_rate:
		game.tick({})
	var bots: Array[FcPlayer] = [game.player_for(1), game.player_for(3)]
	var here: Vector3 = game.player_for(1).controller.state.position
	game.player_for(3).controller.state.position = here + Vector3(0.2, 0.0, 0.0)
	game.player_for(2).controller.state.position = here + Vector3(20.0, 0.0, 0.0)
	var made := GSFpsCommand.new()
	var moves: Array[GSFpsCommand] = [made, made]
	FcBotSpacing.turn(game, bots, moves)
	var apart: float = (moves[1] as GSFpsCommand).move.x - (moves[0] as GSFpsCommand).move.x
	_check(game.player_for(1).controller.state.is_grounded(), "the bots stand on the ground")
	_check(apart > 0.1, "two team mates on one spot strafe apart", "%s %s" % [moves[0], moves[1]])
	_check(made.move == Vector2.ZERO, "the brain's own command is not written")
	var far: Array[GSFpsCommand] = [made]
	var alone: Array[FcPlayer] = [game.player_for(2)]
	FcBotSpacing.turn(game, alone, far)
	_check(far[0] == made, "a bot with nobody near keeps its command")
	# Player 3, a team mate still on top of player 1, is a human here: not one of the driven.
	var driven: Array[FcPlayer] = [game.player_for(1)]
	var kept: Array[GSFpsCommand] = [made]
	FcBotSpacing.turn(game, driven, kept)
	_check(kept[0] == made, "a bot is not steered away from a human team mate inside it")
	_bot_spacing_paths(game, bots)
	game.queue_free()


## gs-sim's pass and the script's give the same commands, and a mod's own spacing is asked with native on.
func _bot_spacing_paths(game: FcGame, bots: Array[FcPlayer]) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var differ := 0
	var turned := 0
	var here: Vector3 = game.player_for(1).controller.state.position
	var before: int = FcBotSpacing.native_passes
	for _round in 100:
		game.player_for(3).controller.state.position = here + Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0))
		var moves: Array[GSFpsCommand] = []
		for _bot in bots:
			var move := GSFpsCommand.new()
			move.move = Vector2(rng.randf_range(-0.7, 0.7), rng.randf_range(-0.7, 0.7))
			move.yaw = rng.randf_range(-180.0, 180.0)
			move.buttons = rng.randi_range(0, 7)
			moves.append(move)
		var native := _spaced(game, bots, moves, true)
		var script := _spaced(game, bots, moves, false)
		differ += int(native != script)
		turned += int(native[0] != _told(moves[0]))
	var passes: int = FcBotSpacing.native_passes - before
	_check(differ == 0 and turned > 20, "native and script turn bots the same", "%d differ, %d turned" % [differ, turned])
	_check(passes == (200 if GSSim.has(&"bot_spacing") else 0), "gs-sim works every pass it has the class for", str(passes))
	game.player_for(3).controller.state.position = here + Vector3(0.2, 0.0, 0.0)
	var stock: RefCounted = FcBotSpacing.spacing
	FcBotSpacing.spacing = (load("res://examples/bot_spacing_own.gd") as GDScript).new()
	var asked: Array[GSFpsCommand] = [GSFpsCommand.new(), GSFpsCommand.new()]
	FcBotSpacing.turn(game, bots, asked)
	FcBotSpacing.spacing = stock
	_check((asked[0] as GSFpsCommand).move == Vector2(0.25, 0.5), "a mod's own nudge is used with native on", str(asked[0]))


## What [method FcBotSpacing.turn] and then [method FcBotSpacing.driven] make of [param moves], as text.
func _spaced(game: FcGame, bots: Array[FcPlayer], moves: Array[GSFpsCommand], native: bool) -> PackedStringArray:
	var was: bool = FcRosterBots.enabled
	FcRosterBots.enabled = native
	var out := PackedStringArray()
	var plain: Array[GSFpsCommand] = moves.duplicate()
	FcBotSpacing.turn(game, bots, plain)
	var nets: Array[FcPlayerNet] = []
	for i in bots.size():
		var net := FcPlayerNet.new()
		net.last_move = moves[i]
		net.last_view_lag = 3.0
		net.last_view_back = 3
		net.last_view_tick = 3
		net.last_view_base = 3
		nets.append(net)
	FcBotSpacing.driven(game, bots, nets)
	for command: GSFpsCommand in plain:
		out.append(_told(command))
	for net in nets:
		out.append("%s %s %s %s %s" % [_told(net.last_move), net.last_view_lag, net.last_view_back, net.last_view_tick, net.last_view_base])
		net.free()
	FcRosterBots.enabled = was
	return out


func _told(command: GSFpsCommand) -> String:
	return var_to_str([command.move, command.yaw, command.pitch, command.buttons])

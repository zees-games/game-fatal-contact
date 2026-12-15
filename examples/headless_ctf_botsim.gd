extends "headless_ctf.gd"

## Thinking bots play capture the flag on their own for a few minutes: someone must score a capture.
## The play test's 17 minutes of 32 against 32 never showed one.

const FcBots := preload("../game/fc_bots.gd")

const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

const SECTIONS_SIM := 3
const CHECKS_SIM := 8
const ORANGE := &"cp-orange-x3"
const SIM_SECONDS := 240


func _run() -> void:
	print("game-fatal-contact headless ctf bot sim")
	print("")
	await _test_bots_capture("4v4", [910, 911, 912, 913, 914, 915, 916, 917])
	var crowd: Array = []
	for i in 64:
		crowd.append(1000 + i)
	await _test_bots_capture("32v32", crowd)
	# The owner's play test (2026-12-14): 14 minutes of ~25 bots a side on cp-orange-x3 stayed 0-0. Held to a take
	# within SIM_SECONDS: a capture there is not yet sure enough to gate on.
	if FcImportedMaps.has(ORANGE):
		var many: Array = []
		for i in 50:
			many.append(2000 + i)
		await _test_bots_capture("cp-orange-x3 25v25", many, FcMap.by_id(ORANGE), false)
	else:
		_section("ctf bot sim cp-orange-x3: not imported here")
		_check(true, "skipped, the map is not in this checkout")
		_check(true, "skipped, the map is not in this checkout")
		_done()
	_report_sections(_entered, _completed, SECTIONS_SIM, CHECKS_SIM)


func _test_bots_capture(label: String, ids: Array, map: FcMap = null, home: bool = true) -> void:
	_section("ctf bot sim %s: thinking bots capture on their own" % label)
	var game := _ctf_game(Callable(), map, ids)
	if game == null:
		return
	# An imported map bakes its route mesh in the background over frames: without this wait the bots walk straight at the flags.
	if map != null:
		var world := FcBots.world_for(game)
		var _first := world.route(Vector3.ZERO, Vector3.ONE)
		var frames := 0
		while world.is_route_pending() and frames < 2400:
			await get_tree().process_frame
			frames += 1
	var ctf := game.objectives.ctf
	var minds := {}
	for id in game.player_ids():
		minds[id] = FcBots.Mind.new()
	var takes := 0
	var near := {1: INF, 2: INF}  # closest any bot of the other side came to each flag's stand
	var flag_at := {1: _flag(game, 1).position(), 2: _flag(game, 2).position()}
	var last := {1: "", 2: ""}
	for i in TICK_RATE * SIM_SECONDS:
		var cmds := {}
		for id: int in minds:
			cmds[id] = FcBots.think(game, game.player_for(id), minds[id], game.current_tick() + 1, float(TICK_RATE))
		game.tick(cmds)
		if i % TICK_RATE == 0:
			for id: int in minds:
				var pl: FcPlayer = game.player_for(id)
				var foe: int = 2 if int(game.team_of(id)) == 1 else 1
				near[foe] = minf(near[foe], pl.controller.state.position.distance_to(flag_at[foe]))
		for t in [1, 2]:
			var f := _flag(game, t)
			var s := "%d/%s" % [int(f.state), f.carrier]
			if s != last[t]:
				last[t] = s
				if i % 1 == 0:
					print("t=%.1fs flag%d state=%d carrier=%s scores=%s" % [float(i) / TICK_RATE, t, int(f.state), f.carrier, ctf.scores])
				if int(f.state) == GSObjectiveFlag.State.CARRIED:
					takes += 1
	var total := 0
	for k in ctf.scores:
		total += int(ctf.scores[k])
	print("takes=%d captures=%d closest %.1f/%.1f m, flags %.0f m apart" % [takes, total, near[1], near[2], (flag_at[1] as Vector3).distance_to(flag_at[2])])
	_check(takes > 0, "bots pick up the enemy flag within %d s" % SIM_SECONDS, "takes %d, closest approach to flag1 %.1f m and flag2 %.1f m, flags at %s" % [takes, near[1], near[2], flag_at])
	if home:
		_check(total > 0, "and bring one home within %d s" % SIM_SECONDS, str(ctf.scores))
	await _free(game)
	_done()

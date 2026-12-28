extends "headless_imported_rides.gd"

## Set by `-- --fallout=<map id>`: the one map the walk-off check visits.
var _fallout_only := ""

## The imported-map suite's fall-out checks over every map. Split out of headless_imported_worlds.gd for file size.


## Pockets the walk honestly finds sealed: the way out is a map teleport or button the converter lists as
## switched off (game-airdrift bsp_mechanics `switched_off`), so the fix is the importer plus a pack republish
## (other repos; Nightly fc-main-red-suites-2). A pit leaves this list when it gets out, and is stale then.
const KNOWN_SEALED: Array[String] = ["steamlab-fix pit 0", "surf_29_12_06 pit 11", "surf_buck_ed_up pit 0", "surf_flowing pit 5", "surf_flowing pit 8", "surf_greatriver pit 7", "surf_japan_ptad pit 7", "surf_poolday pit 8", "surf_xiv_v3b pit 537"]


func _walk_all_pit_exits(sealed: Array[String], report: Array[String], player: FcPlayer) -> void:
	for id in FcMap.imported_ids():
		if _fallout_only != "" and String(id) != _fallout_only:
			continue
		var changed := _game.change_map(FcMap.by_id(id))
		if not changed.ok:
			sealed.append("%s (does not load)" % id)
			continue
		_start_round()
		var tried: Array[Vector3] = []
		for index in _pits_largest_first():
			if tried.size() >= FALLOUT_PER_MAP:
				break
			var cell: Vector3 = _game.map.pits[index]["to"]
			var fresh := true
			for seen in tried:
				if seen.distance_to(cell) < 1.0:
					fresh = false
			if not fresh:
				continue
			tried.append(cell)
			_check_pit_exit(id, index, cell, sealed, report, player)

	for line in report:
		_line("     " + line)

	var fresh_sealed: Array[String] = []
	var known_seen: Array[String] = []
	for entry in sealed:
		if KNOWN_SEALED.has(entry):
			known_seen.append(entry)
		else:
			fresh_sealed.append(entry)
	_check(fresh_sealed.is_empty(), "no destination seals its faller in (%s)" % [fresh_sealed])
	if _fallout_only == "":
		var stale: Array[String] = []
		for entry in KNOWN_SEALED:
			if not known_seen.has(entry):
				stale.append(entry)
		_check(stale.is_empty(), "every known-sealed pocket is still sealed, else drop it from KNOWN_SEALED (%s)" % [stale])

	_done()


## Pit indices of the loaded map, the biggest box first.
func _pits_largest_first() -> Array[int]:
	var order: Array[int] = []
	for index in range(_game.map.pits.size()):
		order.append(index)
	order.sort_custom(func(a: int, b: int) -> bool:
		return (_game.map.pits[a]["box"] as AABB).get_volume() > (_game.map.pits[b]["box"] as AABB).get_volume())
	return order


## Walks a faller out of one pit destination in 8 headings; a cell it cannot leave goes in `sealed`.
func _check_pit_exit(id: Variant, index: int, cell: Vector3, sealed: Array[String], report: Array[String], player: FcPlayer) -> void:
	var best := 0.0
	var best_yaw := 0.0
	var tries: Array[String] = []
	for heading in range(8):
		var yaw := heading * 45.0
		# A respawn, not just a teleport: crouch, modifiers and loadout left by earlier
		# sections change the walking speed and so the reach.
		_game.respawn_player(2)
		player = _game.player_for(2)
		player.controller.teleport(cell, yaw, 0.0)
		_game.tick({})
		var start := player.controller.state.position
		var walked := _walk_forward(player, yaw, start)
		var reach: float = walked[0]
		var lowest: float = walked[1]
		# An edge to walk off is out as well: what a cell has is walls all round and a roof,
		# and a platform open to the sky has a fall, which the map's catch-all makes a
		# drop back into the fight.
		if reach < FALLOUT_OUT_AT and start.y - lowest >= 3.0:
			reach = FALLOUT_OUT_AT
		if reach > best:
			best = reach
			best_yaw = yaw
		tries.append("heading %d: reach %.1f, fell %.1f m, end %s, mode %s" % [heading, reach, start.y - lowest, player.controller.state.position.snapped(Vector3.ONE * 0.1), player.controller.state.mode])
		if best >= FALLOUT_OUT_AT:
			break
	report.append("%s pit %d -> (%.0f, %.0f, %.0f): got %.1f m (yaw %.0f)" % [
		id, index, cell.x, cell.y, cell.z, best, best_yaw])
	if best < FALLOUT_OUT_AT:
		sealed.append("%s pit %d" % [id, index])
		for line in tries:
			_line("       " + line)


## Holds forward from `start` for FALLOUT_WALK seconds; returns [grounded reach, lowest y].
func _walk_forward(player: FcPlayer, yaw: float, start: Vector3) -> Array:
	var reach := 0.0
	var lowest := start.y
	var spawned := int(_game._spawned_tick.get(player.player_id, -1))
	# The signal, not is_alive() after the tick: with no respawn delay (the default since 8517bcdb) a faller killed by the
	# map is back inside the same tick, and read as a respawn with no death it ended the walk at reach 0.
	var deaths := [0]
	var on_death := func(_damage: GSDamage) -> void: deaths[0] += 1
	player.health.died.connect(on_death)
	var in_water := false  # a custom mode (swim, ladder): a body there is not walking, its reach is not counted
	for tick in range(int(TICK_RATE * FALLOUT_WALK)):
		var move := GSFpsCommand.new()
		move.yaw = yaw
		move.move = Vector2(0.0, 1.0)
		move.sanitise()
		_game.tick({player.player_id: [move, GSWeaponCommand.new()]})
		var here := player.controller.state.position
		# A respawn is not a way out. The faller is a bot, and gs-bot sends one that stands still a few seconds with no way off back to a spawn
		# (GSSimRosterBots.unstrand): surf_flowing's noob room, walled all round, "passed" through that on pit 5 and failed on pit 8 by timing alone.
		var spawn_now := int(_game._spawned_tick.get(player.player_id, -1))
		if spawn_now != spawned:
			if deaths[0] == 0 and not in_water:
				break
			spawned = spawn_now
		in_water = player.controller.state.mode >= GSFpsState.FIRST_CUSTOM_MODE
		# Only ground counts: a body walked off a ledge keeps its sideways
		# speed through the whole fall, which is not a way out of a cell.
		if player.controller.state.is_grounded():
			reach = maxf(reach, Vector2(here.x - start.x, here.z - start.z).length())
			# Carried up out of the cell (a lift or push inside it, surf_flowing's exit): standing 3 m
			# above the start is as far out as a walk off an edge, whatever the sideways distance.
			if here.y - start.y >= 3.0:
				reach = maxf(reach, FALLOUT_OUT_AT)
		lowest = minf(lowest, here.y)
		if reach >= FALLOUT_OUT_AT:
			break
	player.health.died.disconnect(on_death)
	return [reach, lowest]


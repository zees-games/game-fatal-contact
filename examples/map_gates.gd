extends RefCounted
## What the map suites read off a converted map's gates and doors: which of them the end of a setup phase acts on, and how they stand.

const FcSimHost := preload("../game/fc_sim_host.gd")
const FcPlayer := preload("../game/fc_player.gd")

## An attack and defend map of several stages: gates behind relays, spawn doors that open on approach, stage spawns.
const MAP := "cp-gold-rush"
const SETUP_SEC := 40.0
## Seconds after the setup in which a gate has to have moved on the client.
const OPENS_WITHIN := 15.0
const DOORS_WITHIN := 60.0
## A door counts as opened by a player when one stands this near its panel as it starts to move.
const DOOR_NEAR_M := 6.0


## The map to play: `-- --map <id>`, or [constant MAP].
static func map_id() -> String:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--map")
	return args[at + 1] if at >= 0 and at + 1 < args.size() else MAP


static func names(list: Array) -> String:
	return ", ".join(list.map(func(e: GSMapEntity) -> String: return "%s %s #%d" % [e.classname, e.targetname, e.index]))


static func states(io: GSMapIO, list: Array) -> Dictionary:
	var out := {}
	for e: GSMapEntity in list:
		var at := snappedf((e as GSMapMoverNode).fraction_at(io.now, io.rate), 0.001) if e is GSMapMoverNode else 0.0
		out[e] = [at, e.enabled, e.alive]
	return out


## Whether a player who walks up to [param door] opens it: by touch, or through a trigger that names it.
static func opens_on_approach(io: GSMapIO, door: GSMapEntity) -> bool:
	if door is GSMapMoverNode and (door as GSMapMoverNode).mover.touch:
		return true
	for e: GSMapEntity in io.entities:
		if e.classname != "trigger_multiple":
			continue
		for link: Dictionary in e.links:
			if str(link["input"]).to_lower() == "open" and io.find(str(link["target"])).has(door):
				return true
	return false


## The doors and brushes the end of the setup opens, followed through relays. [param held] is filled with the doors it only frees: it
## unlocks them, or switches on the trigger that opens them, and a player then does the rest.
static func opened_by_setup(io: GSMapIO, held: Array = []) -> Array:
	var out := []
	var seen := {}
	var ahead := []
	for e: GSMapEntity in io.entities:
		if e.classname == "team_round_timer" and e.enabled:
			ahead.append([e, "onsetupfinished"])
	while not ahead.is_empty():
		var step: Array = ahead.pop_back()
		var from: GSMapEntity = step[0]
		for link: Dictionary in from.links:
			if str(link["output"]) != step[1]:
				continue
			var input := str(link["input"]).to_lower()
			for to: GSMapEntity in io.find(str(link["target"])):
				if to.classname == "logic_relay" and to.enabled and input == "trigger" and not seen.has(to):
					seen[to] = true
					ahead.append([to, "ontrigger"])
				elif to.classname == "trigger_multiple" and not to.enabled and input == "enable":
					for way: Dictionary in to.links:
						if str(way["input"]).to_lower() == "open":
							held.append_array(io.find(str(way["target"])).filter(func(e: GSMapEntity) -> bool: return e is GSMapMoverNode and not held.has(e)))
				elif to is GSMapMoverNode and input == "open" and (to as GSMapMoverNode).locked and not held.has(to):
					continue  # Source ignores Open on a door that is still locked
				elif not out.has(to) and (to is GSMapMoverNode and input in ["open", "toggle", "unlock"]
						or to.classname in ["func_brush", "func_wall_toggle"] and input in ["disable", "kill", "toggle"]):
					if input != "unlock":
						out.append(to)
					elif (to as GSMapMoverNode).locked and not held.has(to):
						held.append(to)
	for e: GSMapEntity in out:
		held.erase(e)
	return out


## The server cvars of a gate suite: with [param bots] on, the match waits in warm-up for the client.
static func server_cvars(bots: int) -> PackedStringArray:
	return PackedStringArray(["mp_setuptime=%d" % int(SETUP_SEC), "fc_minplayers=%d" % (bots + 1), "fc_warmup=3", "fc_timelimit=0"])


## A client on a server process of [param suite]'s kind: what it draws of the gates and doors is what the server told it.
static func play(suite: Node, bots: int) -> void:
	FcSimHost.server_log = "user://logs/sim_server_%s.log" % suite._suite()
	FcSimHost.ask_cvars = server_cvars(bots)
	FcSimHost.ask_map = map_id()
	FcSimHost.ask_mode = "cp"
	if not await suite._start_client():
		return
	var client: Node = suite._client
	var limit := FcSimHost.BOOT_LIMIT_SEC + FcSimHost.JOIN_LIMIT_SEC + 120.0
	var joined: bool = await suite._until(func() -> bool:
		var g: Object = client.get("game")
		return g != null and g.get("map_io") != null and client.get("player") != null, limit)
	suite._check(joined, "the client joins and builds the map's doors", "game=%s player=%s" % [client.get("game"), client.get("player")])
	if not joined:
		return
	var game: Object = client.get("game")
	suite._check(not bool(game.get("is_authority")), "the server, not this process, runs the map")
	var rounds: Object = game.get("map_io").get("rounds")
	var started: bool = await suite._until(func() -> bool: return float(rounds.call("setup_left")) > 0.0, 90.0)
	suite._check(started, "the client hears of the setup phase")
	if started:
		await _watch(suite, game, rounds)
	var text := FileAccess.get_file_as_string(FcSimHost.server_log)
	suite._check(text != "" and not text.contains("SCRIPT ERROR") and not text.contains("Parse Error"), "the server's log has no script error")
	suite._check(not text.contains("GameSpice Map needs"), "the server's native library is current enough for the map")


static func _watch(suite: Node, game: Object, rounds: Object) -> void:
	var tree := suite.get_tree()
	var io: GSMapIO = game.get("map_io").get("world").io
	var held := []
	var gates := opened_by_setup(io, held)
	suite._check(not gates.is_empty() or not held.is_empty(), "%s has gates its setup holds" % map_id())
	var doors := io.entities.filter(func(e: GSMapEntity) -> bool: return e is GSMapMoverNode and not gates.has(e))
	var left: float = rounds.call("setup_left")
	suite._check(left > SETUP_SEC * 0.25 and left <= SETUP_SEC + 1.0, "enough of the setup is left to watch, and no more than the server gave it", "%.1f s" % left)
	var shut := states(io, gates)
	var still := states(io, doors)
	var held_shut := states(io, held)
	var early := {}
	var opened := {}
	var by_player := {}
	while float(rounds.call("setup_left")) > 0.3:
		await tree.process_frame
		_moved(io, gates, shut, early)
		_moved(io, held, held_shut, early)
		_near_doors(game, io, doors, still, by_player)
	suite._check(early.is_empty(), "%d gates stay shut on the client through %.0f s of setup" % [gates.size() + held.size(), left], names(early.keys()))
	var until := Time.get_ticks_msec() + int(OPENS_WITHIN * 1000.0)
	while Time.get_ticks_msec() < until:
		await tree.process_frame
		_moved(io, gates, shut, opened)
	suite._check(opened.size() == gates.size(), "%d of %d gates open on the client once the setup ends" % [opened.size(), gates.size()],
			names(gates.filter(func(e: Variant) -> bool: return not opened.has(e))))
	if not doors.any(func(e: GSMapEntity) -> bool: return opens_on_approach(io, e)):
		print("  note: %s has no door that opens on approach" % map_id())
		return
	# The setup's bots may all stand at the gates before the client has joined: the fight that follows sends some back to their spawn.
	var doors_until := Time.get_ticks_msec() + int(DOORS_WITHIN * 1000.0)
	while by_player.is_empty() and Time.get_ticks_msec() < doors_until:
		await tree.process_frame
		_near_doors(game, io, doors, still, by_player)
	suite._check(not by_player.is_empty(), "%d spawn doors open on the client as players walk up to them" % by_player.size(), "%d doors watched" % doors.size())
	print("  note: doors %s" % names(by_player.keys()))


static func _moved(io: GSMapIO, list: Array, was: Dictionary, into: Dictionary) -> void:
	var now := states(io, list)
	for e: Variant in list:
		if now[e] != was[e]:
			into[e] = true


static func _near_doors(game: Object, io: GSMapIO, doors: Array, was: Dictionary, into: Dictionary) -> void:
	var now := states(io, doors)
	for e: Variant in doors:
		if now[e] == was[e] or into.has(e):
			continue
		var at: Vector3 = (e as GSMapEntity).origin(io)
		for id: int in game.call("player_ids"):
			var p: FcPlayer = game.call("player_for", id)
			if p != null and p.is_alive() and p.global_position.distance_to(at) < DOOR_NEAR_M:
				into[e] = true
				break

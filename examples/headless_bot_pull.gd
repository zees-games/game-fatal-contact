extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNetBridge := preload("../game/fc_net_bridge.gd")
const FcPlayerNet := preload("../game/fc_player_net.gd")
const FcKillViewServer := preload("../game/fc_killview_server.gd")
const FcKillViewNative := preload("../game/fc_killview_native.gd")

## A bot's replicated copy is pulled only on the ticks a snapshot is written (`FcPlayerNet.skip_idle_pull`). The same bots on dm_box play the same match through the server's bridge with it off and on: every bot's
## position, view, health and commands every tick, and every replicated property of every bot on every snapshot tick as it goes out on the wire, are identical. Only what is sent is read from those properties, so that is the whole claim.
## The kill view asks for an eye only on the ticks its ring keeps one (`FcKillViewServer.ask_due_only`): with it off and on, every bot's kill view clip, read every second, is identical too.
## The first match builds those samples in script (`sv_killview_native` off), the second in gs-sim where the library has it.

const TICK_RATE := 66
const SNAPSHOT_RATE := 33
const BOTS := 16
const SECONDS := 12.0

const SECTIONS := 1
const CHECKS := 9

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: a bot's idle pulls are skipped and nothing sent changes")
	_section("the same match and the same snapshots, every tick pulled or not")
	var was: bool = FcPlayerNet.skip_idle_pull
	var was_due: bool = FcKillViewServer.ask_due_only
	FcPlayerNet.skip_idle_pull = false
	FcKillViewServer.ask_due_only = false
	var was_native: bool = FcKillViewNative.enabled
	FcKillViewNative.enabled = false
	var every := await _play()
	FcPlayerNet.skip_idle_pull = true
	FcKillViewServer.ask_due_only = true
	FcKillViewNative.enabled = true
	var taken_before: int = FcKillViewNative.taken
	var skipped := await _play()
	FcPlayerNet.skip_idle_pull = was
	FcKillViewServer.ask_due_only = was_due
	var taken: int = FcKillViewNative.taken - taken_before
	_check(taken > 1000 or not FcKillViewNative.available(), "gs-sim stored the second match's kill view samples (none without its library)", "%d taken" % taken)
	FcKillViewNative.enabled = was_native
	_check(every[0].size() > 100 and every[1].size() > 100, "the match was played (%d ticks, %d snapshots)" % [every[0].size(), every[1].size()])
	_check(every[0] == skipped[0], "the simulation is identical, tick for tick", "first differing tick %d%s" % [_first_diff(every[0], skipped[0]), _entry_diff(every[5], skipped[5], _first_diff(every[0], skipped[0]))])
	_check(every[1] == skipped[1], "every bot's replicated properties are identical on every snapshot tick", "first differing snapshot %d" % _first_diff(every[1], skipped[1]))
	_check(int(every[4]) > 50 and every[3] == skipped[3], "every bot's kill view clip is identical, asked every tick or only when due (%d clips)" % int(every[4]), "first differing read %d" % _first_diff(every[3], skipped[3]))
	_check(int(every[2]) == 0, "pulling every tick leaves no copy behind between snapshots", "%d stale" % int(every[2]))
	_check(int(skipped[2]) > 50, "and the skip really skipped: copies behind the sim between snapshots", "%d stale" % int(skipped[2]))
	var most: int = skipped[6]
	_check(most > 0 and most <= ceili(BOTS / 3.0), "the kill view builds a third of the eyes a tick, never all at once", "%d of %d on one tick" % [most, BOTS])
	_check(int(skipped[7]) > 1000 and int(skipped[8]) == 0, "and a living bot keeps a row every third tick", "%d on time, %d not" % [skipped[7], skipped[8]])
	_done()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _section(title: String) -> void:
	_entered += 1
	print("")
	print("-- %s" % title)


func _done() -> void:
	_completed += 1


func _first_diff(a: PackedStringArray, b: PackedStringArray) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())


## The bots whose entries differ at a tick: "id:x,y,z,yaw,pitch,health" for the every-tick run and the skipping run.
func _entry_diff(a: PackedStringArray, b: PackedStringArray, tick: int) -> String:
	if tick < 0 or tick >= a.size() or tick >= b.size():
		return ""
	var ea := a[tick].split(" ")
	var eb := b[tick].split(" ")
	var out := ""
	for i in mini(ea.size(), eb.size()):
		if ea[i] != eb[i]:
			out += " | every %s vs skip %s" % [ea[i], eb[i]]
	return out


## One match through a server bridge: [sim digests per tick, property digests per snapshot, stale copies seen between
## snapshots, kill view clip digests per second, clips read, each tick's entries before digesting,
## most kill view rows kept on one tick, rows three ticks after the last, rows not].
func _play() -> Array:
	var game := _make_game()
	# A drop's roll and spin (and the random cap) come from the drop layer's own stream, randomised per layer:
	# unseeded, a dropped weapon rests somewhere else each match and a bot fetching it looks somewhere else.
	# Both matches seed it alike, so the only difference left between them is the pull mode.
	game.weapon_drops.seed_rng(0x5eed)

	var net := GSNetManager.new()
	net.name = "Net_%s" % game.name
	net.is_server = true
	net.service_scope = &"server"
	net.local_peer_id = 1
	net.auto_tick = false
	net.config_file = ""
	net.config = GSNetConfig.new()
	net.config.tick_rate = TICK_RATE
	net.config.snapshot_rate = SNAPSHOT_RATE
	net.config.world_extent = FcGame.NET_WORLD_EXTENT
	add_child(net)
	var _net_ok := net.setup()
	var bridge := FcNetBridge.new()
	bridge.name = "Bridge_%s" % game.name
	add_child(bridge)
	var _attached := bridge.attach(game, net)
	net.messages.seal()
	net.start()
	for i in BOTS:
		var _id := bridge.add_bot("Bot%d" % i)
	await get_tree().process_frame

	var sims := PackedStringArray()
	var raws := PackedStringArray()
	var snaps := PackedStringArray()
	var stale := 0
	var clips := PackedStringArray()
	var clip_count := 0
	var ids := bridge.bot_ids()
	var tally := {"most": 0, "on_time": 0, "off_time": 0, "ticks": {}}
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick() + 1
		bridge.server_tick(tick)
		var sim := PackedStringArray()
		var props := PackedStringArray()
		var snapshot: bool = int(net.get(&"_ticks_since_snapshot")) == 0
		for id in ids:
			var b: FcPlayerNet = bridge.behaviour_for(id)
			if b == null or b.player == null:
				sim.append("-")
				continue
			var state: GSFpsState = b.player.controller.state
			sim.append("%d:%.5f,%.5f,%.5f,%.5f,%.5f,%.3f" % [id, state.position.x, state.position.y, state.position.z, state.yaw, state.pitch, b.player.health.health])
			if snapshot:
				for declaration: GSNetVar in b.net_vars:
					# As a receiver decodes it: FcPlayerNet.hold_subquantum keeps a raw value that quantises the same.
					props.append(var_to_str(declaration.wire_value(b.get(declaration.property))))
				props.append(str(b.identity.always_relevant))
			elif b.net_position != state.position:
				stale += 1
		_tally_rows(game, bridge, ids, tally)
		sims.append(" ".join(sim).md5_text())
		raws.append(" ".join(sim))
		if tick_index % TICK_RATE == TICK_RATE - 1 and bridge.killview != null:
			var now := float(game.current_tick()) / float(game.tick_rate)
			var clip := PackedStringArray()
			for id in ids:
				var made := bridge.killview.ring.clip_for(id, now - 0.5)
				clip.append(var_to_str(made.value["f"]) if made.ok else "-")
				clip_count += int(made.ok)
			clips.append(" ".join(clip).md5_text())
		if snapshot:
			snaps.append(" ".join(props).md5_text())
		# One physics step every 8 ticks, never "a frame" (headless_botthreads).
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	for node: Node in [bridge, net, game]:
		remove_child(node)
		node.queue_free()
	await get_tree().process_frame
	return [sims, snaps, stale, clips, clip_count, raws, tally.most, tally.on_time, tally.off_time]


## Counts the kill view rows kept this tick, and whether each living bot's row came three ticks after its last.
func _tally_rows(game: Object, bridge: Object, ids: Array, tally: Dictionary) -> void:
	var rows := 0
	var row_ticks: Dictionary = tally.ticks
	for id: int in ids:
		var b: FcPlayerNet = bridge.behaviour_for(id)
		if bridge.killview == null or b == null or b.player == null or not b.player.is_alive():
			row_ticks.erase(id)
			continue
		var time: Variant = bridge.killview.ring.get(&"_newest").get(id)
		if time == null or roundi(float(time) * game.tick_rate) != game.current_tick():
			if row_ticks.has(id) and game.current_tick() - int(row_ticks[id]) >= 3:
				tally.off_time += 1
			continue
		rows += 1
		if row_ticks.has(id):
			tally.on_time += int(game.current_tick() - int(row_ticks[id]) == 3)
			tally.off_time += int(game.current_tick() - int(row_ticks[id]) != 3)
		row_ticks[id] = game.current_tick()
	tally.most = maxi(tally.most, rows)


## A headless authority game on dm_box with no warm-up, named after the pull mode.
func _make_game() -> FcGame:
	var game := FcGame.new()
	game.name = "Arena_%s" % ("skip" if FcPlayerNet.skip_idle_pull else "every")
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.match_node.rules.respawn_delay_sec = 1.0
	game.start(0)
	return game

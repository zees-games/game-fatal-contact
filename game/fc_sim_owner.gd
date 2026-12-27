extends Node
## The solo server process obeying its owner: the one loopback player it was started for runs its console (bot_quota, bot_difficulty, sv_cheats, fc_mode and the rest) and two verbs of its own:
## `host_change <map|-> [mode]`, awaited so the answer is the real result, `host_pause 0|1`, and `host_local <id>` for a map dropped onto the client's window (its M menu lists this process's catalogue).

const FcModule := preload("fc_module.gd")
const FcMaps := preload("fc_maps.gd")
const FcHostStages := preload("fc_host_stages.gd")
const FcHostWire := preload("fc_host_wire.gd")
const CHANNEL := "arena.sim_owner"
const KEEP_ALIVE_SEC := 5.0

var server: GSServer = null
var module: FcModule = null


func setup(with_server: GSServer, with_module: FcModule) -> void:
	server = with_server
	module = with_module
	module.bridge.host_line_fn = _on_line
	# Solo plays a map until its player changes it: no map clock, so no vote and no rotation.
	if module.maps != null and module.maps.session != null:
		module.maps.session.map_seconds = 0.0
		module.maps.session.time_limit.duration = 0.0
	# The packs a solo menu lists, so a pick of one can be changed to (fetched on the change).
	if module.maps != null and module.maps.session != null:
		var catalogue: GSMapCatalogue = module.maps.session.catalogue
		var _adopted := FcMaps.adopt_delivered(catalogue, FcMaps.standalone_keys(catalogue))


## `bot_quota N` means N players, the owner included, as solo counts it: the server's `fill`.
## Only once the owner is in; before that `fill` would add a bot in the owner's place.
func _process(_delta: float) -> void:
	if owner_peer() == 0:
		return
	set_process(false)
	var quota: GSBotQuota = module.get("_bot_quota")
	if quota != null and quota.mode_cvar != null:
		quota.quota_cvar.force_set(String.num_int64(quota.quota_cvar.get_int() + 1))
		quota.mode_cvar.force_set("fill")


## The first remote session: the client that started this process.
func owner_peer() -> int:
	for session: GSClientSession in server.sessions():
		if not session.local:
			return session.peer_id
	return 0


func _on_line(peer_id: int, seq: int, line: String) -> void:
	if peer_id != owner_peer():
		return
	var words := line.strip_edges().split(" ", false)
	var verb := words[0].to_lower() if not words.is_empty() else ""
	var answer := ""
	var result := GSResult.success(null)
	match verb:
		"host_change":
			var beat := _keep_alive(peer_id, seq)
			result = await _change(words[1] if words.size() > 1 else "-", words[2] if words.size() > 2 else "-")
			beat.queue_free()
		"host_names":
			_send_names(peer_id, seq)
		"host_local":
			result = list_local(words[1] if words.size() > 1 else "")
			if result.ok:
				answer = str(result.value)
		"host_pause":
			if words.size() > 1:
				module.bridge.host_paused = words[1].to_int() != 0
			answer = "%s at tick %d" % ["paused" if module.bridge.host_paused else "running", module.game.current_tick()]
		_:
			var ctx := GSCmdContext.console("", PackedStringArray())
			ctx.address = "owner"
			# The owner's own body: what `@me` and a bare `give` or `noclip` act on.
			for session in server.sessions():
				if session.peer_id == peer_id:
					ctx.session = session
			ctx.reply_sink = func(text: String) -> void: module.bridge.send_host_reply(peer_id, seq, false, true, text)
			result = server.console.execute(line, ctx)
	if not result.ok:
		answer = result.error.message
	module.bridge.send_host_reply(peer_id, seq, true, result.ok, answer)


## An empty reply line at once and every [constant KEEP_ALIVE_SEC] while a change runs: the owner's
## [code]FcHostConsole.ask[/code] counts silence, and a change waits for every download and the build.
func _keep_alive(peer_id: int, seq: int) -> Timer:
	var beat := Timer.new()
	beat.wait_time = KEEP_ALIVE_SEC
	beat.process_mode = Node.PROCESS_MODE_ALWAYS
	beat.timeout.connect(func() -> void: module.bridge.send_host_reply(peer_id, seq, false, true, ""))
	add_child(beat)
	beat.start()
	module.bridge.send_host_reply(peer_id, seq, false, true, "")
	return beat


## The map first, then the mode on it: a mode the map cannot host is refused and the map stays changed.
func _change(map_id: String, mode_id: String) -> GSResult:
	var game: Object = module.game
	if map_id != "-" and map_id != "":
		# A map dropped onto the client's window after this process started is not in its catalogue yet.
		var listed: GSMapCatalogue = module.maps.session.catalogue if module.maps != null and module.maps.session != null else null
		if listed != null and not listed.has(StringName(map_id)):
			var _local := FcMaps.add_local(listed, StringName(map_id))
		FcHostStages.mark("host_change %s asked" % map_id)
		var changed: GSResult = await module.maps.change_to(StringName(map_id))
		FcHostStages.mark("host_change %s answered" % map_id)
		if not changed.ok:
			return changed
	if mode_id != "-" and mode_id != "" and String(game.mode.id) != mode_id:
		var _set: GSResult = server.console.execute("fc_mode %s" % mode_id)
		# The mode's map change runs at the top of the next tick (gs_tick_gate.gd); judge it after.
		await game.tick_gate.reached()
		if String(game.mode.id) != mode_id:
			return GSResult.fail(GSError.CODE_STATE, "This map cannot play %s." % mode_id)
	return GSResult.success(String(game.map.id))


## Lists the dropped map [param map_id] (found in user://maps, shared with the client) in this process's catalogue, so the
## owner's M menu offers it at once; a map dropped again replaces its row. Answers with its title.
func list_local(map_id: String) -> GSResult:
	var listed: GSMapCatalogue = module.maps.session.catalogue if module.maps != null and module.maps.session != null else null
	if listed == null:
		return GSResult.fail(GSError.CODE_STATE, "no map catalogue")
	if map_id == "" or not FcMaps.add_local(listed, StringName(map_id)):
		return GSResult.fail(GSError.CODE_INVALID, "%s is not a local map here" % map_id)
	return GSResult.success(listed.get_map(StringName(map_id)).name_or_id())


## Every command and cvar name, a full reply of them at a time: what the owner's Tab and launch lines know.
func _send_names(peer_id: int, seq: int) -> void:
	var line := ""
	var words: PackedStringArray = server.console.command_names() + server.console.cvar_names()
	# `give`'s arguments, for the owner's Tab: `w:` a weapon, `a:` an attachment (FcHostSource).
	for weapon: String in server.console.complete_argument("give", "", 0):
		words.append("w:" + weapon)
	for attachment: String in server.console.complete_argument("give", "", 1):
		words.append("a:" + attachment)
	for known: String in words:
		if line.length() + known.length() >= FcHostWire.REPLY_CHARS:
			module.bridge.send_host_reply(peer_id, seq, false, true, line)
			line = ""
		line += known + " "
	if line != "":
		module.bridge.send_host_reply(peer_id, seq, false, true, line)

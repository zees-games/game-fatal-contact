extends Node

const FcGame := preload("fc_game.gd")
const FcNetLink := preload("fc_net_link.gd")
const FcPlayer := preload("fc_player.gd")
const FcChatRelay := preload("fc_chat_relay.gd")
const FcModTools := preload("fc_mod_tools.gd")

## Chat, voice and moderation on a dedicated Fatal Contact server.
##
## [b]This is the second file in the project that names gs-server, and the first
## version of this work tried very hard for it to be the first.[/b] [FcModule] is
## the bridge between a game and a server; this is the bridge between a server and
## three addons that are not about the game at all — who may speak, who may be heard,
## and who is allowed in. Folding it into the module made a five-hundred-line file
## whose two halves shared nothing, so it is its own node and the rule is now "two
## files name gs-server, and here is what each is for".
##
## [codeblock]
## gs-chat        the policy: channels, audiences, sanitisation, rate limits,
##                 command prefixes. NOT the transport.
## gs-server      the transport: it already has a chat RPC on both ends.
## gs-voice       the whole path, because gs-server has no voice at all.
## gs-moderation  who is banned, gagged or muted, durably.
## [/codeblock]
##
## [b]gs-chat and gs-server's own chat are not two chat systems here.[/b] They would
## be if both delivered lines, so exactly one does: the `player_chat` event is hooked
## and [b]cancelled[/b], the text goes to [GSChatRouter] instead, and the router's
## `send_fn` hands each recipient's line back to gs-server's manager to put on the
## wire. What that buys is everything gs-server's chat does not have — a radius
## channel, a whisper, markup and invisible-character stripping, per-channel history, a
## backlog for a joining player, and `!` commands the game can claim.
##
## [b]gs-moderation exists because gs-server's mute is two booleans on a session
## object, and a session dies with its connection.[/b] A muted player reconnects and
## talks. Every punishment issued here is a durable record with an expiry and a scope,
## and the two registry services it publishes — `gs_mute_source` and `gs_ban_source`
## — are consulted by gs-chat's router, gs-voice's router and gs-server's admission
## check without any of the four importing another.

const CHANNEL := "arena.services"

## Where the chat relay reads its own settings from, when the host assigned none.
##
## `user://` rather than `res://`: it is an operator's file on a running server, and an
## exported build cannot be written to. Absent is the normal case and costs nothing -- the
## file layer is skipped and the environment and command line still apply, which is how a
## container turns the relay on without a file at all.
const RELAY_CONFIG_PATH := "user://chat_relay.json"

## Channel ids. StringNames, so a typo is an identifier rather than a string that
## silently never matches.
const CH_ALL := &"all"
const CH_TEAM := &"team"
const CH_NEAR := &"near"
const CH_WHISPER := &"whisper"

## A player said something the router accepted.
signal said(peer: int, message: GSChatMessage)

## A player typed a `!command`. The module claims the ones it knows.
signal command_entered(peer: int, command: String, args: PackedStringArray)

@export_group("Moderation")

## Where punishments live. Empty keeps them in memory, which loses them on restart.
@export_file("*.json") var punishments_file: String = ""

## What this server's punishments apply to. Empty means every server that shares the
## store, which is what a single-community deployment wants.
##
## [b]The unconfigured case is the one that has to work.[/b] gs-moderation shipped
## with a server that had no scope seeing no scoped punishments — so the only case a
## one-server community ever has was the case that silently enforced nothing.
@export var server_scope: String = ""

@export_group("Website chat")

## The relay's configuration. Left null, a default is built and the relay stays OFF.
##
## Off is the right default for the same reason `pg_arena` is: a relay carries what your
## players type to a web page and back, and that is an operator's decision rather than a
## consequence of installing an addon.
@export var relay_config: GSChatRelayConfig = null

@export_group("Voice")

## Whether voice is relayed at all.
@export var voice_enabled: bool = true

## Metres a proximity packet carries.
@export_range(0.0, 500.0, 1.0) var voice_range: float = 40.0

var server: GSServer = null
var game: FcGame = null
var link: FcNetLink = null

var chat: GSChatRouter = null
var voice: GSVoiceRouter = null
var moderation: GSModerationManager = null

## gs-moderation's live tools — noclip, god, slay, bring and the rest — with this game's
## handlers in them. [FcModule] puts their commands on the console.
var mod_tools: GSModTools = null

## The website chat relay, when one is configured. See [method _build_relay].
var relay: GSChatRelay = null

## The backbone client the relay posts through. Assigned by the module BEFORE
## [method setup], because [FcIdentity] is what owns one and is built first.
##
## [b]An [Object], not a [GSBackboneClient].[/b] Same reasoning as gs-chat's own: this
## file is happy to name the type and the relay is not, and keeping one spelling across
## the seam means the duck-typed contract is the only contract.
var backbone: Object = null

var _started: bool = false

## Latched by [method claim_command] for the duration of one command dispatch.
var _command_claimed: bool = false


## Builds all three. Call from the module's load, after the game is found.
func setup(p_server: GSServer, p_game: FcGame, p_link: FcNetLink) -> GSResult:
	if _started:
		return GSResult.fail(GSError.CODE_STATE, "Already set up.")

	if p_server == null or p_game == null:
		return GSResult.fail(
			GSError.CODE_STATE, "Services need a server and a game."
		)

	server = p_server
	game = p_game
	link = p_link

	# Moderation FIRST, and the order is load-bearing. It publishes `gs_mute_source`
	# on `_ready`, and both routers below look that name up when they start — a chat
	# router that started first would find nothing, warn once, and then enforce no gag
	# for the life of the server.
	var moderated: GSResult = await _build_moderation()

	if not moderated.ok:
		return moderated

	# After moderation so every action lands on the target's history.
	_build_mod_tools()

	var chatted := _build_chat()

	if not chatted.ok:
		return chatted

	# After chat, because it needs the router; not fatal, because a relay that cannot
	# start is a server that still runs a perfectly good match.
	var relayed := _build_relay()
	GSLog.result(CHANNEL, "the website chat relay", relayed)

	if voice_enabled:
		var voiced := _build_voice()

		if not voiced.ok:
			return voiced

	_started = true
	return GSResult.success(self)


# --- The website relay -----------------------------------------------------

## Joins this server's chat to its room on the website.
##
## [b]Three seams, and every one of them points at something that already existed.[/b]
## The backbone client is gs-auth's. The permission answer is gs-server's admin
## manager, through `uid_has_permission` — the method written for exactly this, deciding
## what somebody may do when they are not connected. The command runner is the console,
## with a context built the way RCON builds one.
##
## Nothing here is a new policy. A relayed command is checked against the same file, by
## the same flags, as the same person typing it in game.
func _build_relay() -> GSResult:
	if relay_config == null:
		relay_config = GSChatRelayConfig.new()

		# LAYERED, and it was not. A `GSConfig` is exported defaults, then a JSON file,
		# then the environment, then the command line -- and a config that is merely `new()`d
		# has only the first of those, so `GS_CHAT_RELAY_ENABLED=1` and
		# `--chat-relay-enabled` both did nothing. The relay could be turned on only by a
		# host that assigned a config object, and no host in this family assigns one: the
		# whole addon was unreachable from every documented route, in all five games, with
		# nothing erroring, because a disabled relay is a legitimate configuration.
		#
		# Only on the config this builds. A config the host handed over is the host's, and
		# re-layering it here would overwrite a deliberate choice with an environment
		# variable somebody set for a different server.
		var layered := relay_config.load_layered(RELAY_CONFIG_PATH)
		if not layered.ok:
			GSLog.warn(CHANNEL, "the chat relay configuration is not usable", {
				"why": str(layered.error),
			})
			return GSResult.success(null)

	if not relay_config.enabled:
		return GSResult.success(null)

	if backbone == null:
		# **Found, not handed over.** A backbone client is built by whatever owns the
		# server's credential — gs-server-deploy's `TmcReport`, or this game's own
		# identity layer — and a relay built during module load exists before any host
		# could assign one. `GSBackboneClient` publishes itself under this name for
		# exactly that reason; the ordering trap is the one that left gs-server's audit
		# log unopened in every default configuration.
		backbone = GSRegistry.get_service(&"gs_backbone_client")

	if backbone == null:
		# Info and success, not a failure, and the difference matters now that the relay
		# can be turned on by an environment variable. A deployment that exports
		# `GS_CHAT_RELAY_ENABLED=1` for a whole fleet and holds a credential for only some
		# of them is the ordinary case -- and a red line on every boot of the others is this
		# family's own "a warning that reads like a setting nobody filled in", which is how
		# a real one stops being read. The line names what to do, which is the only part an
		# operator can act on.
		GSLog.info(
			CHANNEL,
			"the chat relay is on but there is no backbone client, so it will not start",
			{"fix": "put a server-scoped integration token in the listing configuration"}
		)
		return GSResult.success(null)

	relay = FcChatRelay.new()
	(relay as FcChatRelay).server = server
	relay.name = "ChatRelay"
	relay.router = chat
	relay.config = relay_config
	relay.client = backbone
	relay.permission_fn = _uid_has_permission
	relay.command_fn = _run_relayed_command
	relay.commands_fn = _relay_command_document

	add_child(relay)

	var started := relay.start()

	if not started.ok:
		remove_child(relay)
		relay.queue_free()
		relay = null
		return started

	relay.site_command.connect(_on_site_command)

	# [b]Tell the clients.[/b] A player whose lines already reach a page they are looking
	# at does not need a chat box in front of the game, and a player whose lines reach
	# nothing but this server needs one badly. Only the server knows which, so only the
	# server can say; what a client then does with the answer is its own, and its own
	# setting can override it in both directions.
	if server != null and server.chat != null:
		server.chat.watch_relay(relay)

	return GSResult.success(relay)


func _uid_has_permission(uid: String, flag: String) -> bool:
	if server == null or server.admins == null:
		return false
	return server.admins.uid_has_permission(uid, flag)


## Runs a command typed on the website, as the site member who typed it.
##
## [b]gs-server's, not this game's.[/b] Every game in this family that has a relay needs
## exactly this and the glue is identical in all of them — a context built by hand, the
## uid's own flags on it, the console asked. Five copies of that is the shape this tree
## has shipped in four shell scripts and three vendoring lists, so it lives in
## `GSServer.run_command_as_uid` and this is the call.
func _run_relayed_command(
	uid: String, command: String, args: PackedStringArray, source: int
) -> void:
	if server == null:
		return

	for reply in server.run_command_as_uid(uid, command, args, source):
		GSLog.info(CHANNEL, "relayed command reply", {"uid": uid, "line": reply})


func _on_site_command(uid: String, command: String, allowed: bool) -> void:
	# Audited either way. A refusal is the half worth having a record of: it is somebody
	# trying to drive the server from a web page without the rights to.
	if server != null and server.audit != null:
		server.audit.record(
			"relay_command", "web:%s" % uid, command, {"allowed": allowed}
		)


# --- Moderation ------------------------------------------------------------

func _build_moderation() -> GSResult:
	moderation = GSModerationManager.new()
	moderation.name = "Moderation"
	moderation.server_scope = server_scope
	moderation.register_mute_source = true
	moderation.register_ban_source = true

	if punishments_file != "":
		var file_store := GSPunishmentStoreFile.new()
		file_store.path = punishments_file
		moderation.store = file_store

	# How a peer maps to a person. gs-moderation's documented seam, and it has to be
	# set here because only the host knows: a peer id is reassigned the moment somebody
	# reconnects, and a ban keyed on one would be served to the next player to join.
	moderation.key_for_peer = func(peer: int) -> String:
		var session := server.session_of(peer)

		if session == null:
			return ""

		return GSPunishmentSubject.for_uid(session.uid())

	add_child(moderation)

	# Awaited and assigned to a typed variable, which is the pattern this family's
	# notes insist on: a punishment store may be a shared database behind a
	# community's four servers, and an un-awaited coroutine returns at its first
	# suspension — so the branch below would be reading a Signal.
	var loaded: GSResult = await moderation.load_all()

	if not loaded.ok:
		# Not fatal, and loudly not silent. A server whose punishment store could not
		# be read is a server enforcing nothing, and the operator has to know that
		# rather than find out when a banned player walks back in.
		GSLog.warn(CHANNEL, "the punishment store could not be read", {
			"why": loaded.error.message
		})

	return GSResult.success(moderation)


# --- Chat ------------------------------------------------------------------

## The live tools, with this game's verbs. See `FcModTools` for what each one does.
func _build_mod_tools() -> void:
	mod_tools = GSModTools.new()
	mod_tools.name = "ModTools"
	# Two servers in one process — a test, a listen server — must not fight over one
	# registry name, and nothing looks the tools up by it.
	mod_tools.register_service = false
	mod_tools.manager = moderation
	mod_tools.immunity_fn = func(id: StringName) -> int:
		var session := server.session_by_userid(String(id).to_int()) if String(id).is_valid_int() else null
		return session.immunity if session != null else 0
	mod_tools.position_fn = func(id: StringName) -> Variant:
		return FcModTools.position_of(game, id)
	mod_tools.teleport_fn = func(id: StringName, to: Variant) -> void:
		FcModTools.teleport(game, id, to)

	var table := FcModTools.handlers(game)
	for action: Variant in table:
		mod_tools.handlers[action] = table[action]

	var refusals := FcModTools.unsupported()
	for action: Variant in refusals:
		mod_tools.unsupported_reasons[action] = refusals[action]

	for action in FcModTools.PERSIST_ON_RESPAWN:
		if not mod_tools.persist_on_respawn.has(action):
			mod_tools.persist_on_respawn.append(action)

	add_child(mod_tools)


func _build_chat() -> GSResult:
	chat = GSChatRouter.new()
	chat.name = "Chat"
	chat.rules = _chat_rules()
	# The defaults are everyone/team/direct. This game wants a radius channel as well,
	# so the channels are installed by hand below.
	chat.install_default_channels = false
	chat.handle_me_command = true

	_wire_chat_callbacks()

	add_child(chat)

	var started := chat.start()

	if not started.ok:
		return started.wrap("Fatal Contact chat router could not start")

	for channel in _channels():
		var added := chat.add_channel(channel)

		if not added.ok:
			return added.wrap("A chat channel was refused")

	_hook_chat_events()

	return GSResult.success(chat)


## The lookups the router calls: names, keys, teams, positions, admin and gag tests.
func _wire_chat_callbacks() -> void:
	chat.send_fn = _send_chat
	chat.peers_fn = _playing_peers
	chat.name_fn = func(peer: int) -> String:
		var session := server.session_of(peer)
		return session.display_name if session != null else "unnamed"

	# The durable key, which is the session id and not the peer id. Everything that
	# outlives a connection — a gag, a history row, a report — is filed under this.
	chat.key_fn = func(peer: int) -> String:
		var session := server.session_of(peer)
		return str(session.userid) if session != null else ""

	chat.team_fn = func(peer: int) -> StringName:
		var player := _player_of(peer)
		return StringName(str(player.team)) if player != null else &"0"

	chat.position_fn = func(peer: int) -> Vector3:
		var player := _player_of(peer)
		return player.controller.state.position if player != null else Vector3.ZERO

	chat.is_admin_fn = func(peer: int) -> bool:
		var session := server.session_of(peer)
		return session != null and session.permissions.has(GSAdminFlags.CHAT)

	# Consulted only when no `gs_mute_source` is registered. gs-moderation registers
	# one above, so this is the fallback for a build without it — and it reads
	# gs-server's own per-session flag, which is exactly the thing that does not
	# survive a reconnect.
	chat.gag_fn = func(peer: int) -> bool:
		var session := server.session_of(peer)
		return session != null and session.gagged


## Connects the router to the game and intercepts gs-server's chat events.
func _hook_chat_events() -> void:
	chat.message_accepted.connect(_on_message_accepted)
	chat.command_entered.connect(_on_command_entered)

	# The interception. gs-server's chat manager sanitises, rate limits and then
	# broadcasts; cancelling the event stops the broadcast and leaves everything before
	# it — which is the half that is genuinely gs-server's job, because it holds the
	# session.
	# gs-chat makes the join and leave notices (`join_notice` in add_peer), so gs-server's
	# would be a second one on a second path. hungario and Playlot do the same; while
	# the client drew gs-chat's notice as a bare name the duplicate went unnoticed.
	if server.chat != null:
		server.chat.announce_joins = false

	if server.events != null:
		server.events.hook_pre("player_chat", _on_player_chat)

		# **And `player_command`, without which none of this game's chat commands
		# exist.** gs-server's chat manager checks for a command prefix BEFORE it
		# fires `player_chat`, and `_handle_command` returns on every path — including
		# the unknown-command one, which is silently ignored. Its prefixes are `["!",
		# "/"]`, identical to `GSChatRules`'.
		#
		# So a line beginning with `!` never reached `GSChatRouter` at all, and
		# `command_entered` — which this game connects, and which `_on_chat_command`
		# below switches on — **could not fire.** `!nominate`, `!timeleft`, `!score`
		# and `!stats` have no console equivalent and therefore did nothing whatever;
		# `!rtv` and `!vote` only appeared to work because gs-server has commands of
		# those names of its own.
		#
		# `player_command` is fired before the console lookup and is cancellable, which
		# is exactly the seam for this: the game gets first refusal, claims what it
		# knows, and anything it does not claim carries on to the console as before.
		server.events.hook_pre("player_command", _on_player_command)


## The four channels this server runs.
##
## [b]A radius channel on a deathmatch server is not a novelty.[/b] It is the only one
## of the four whose audience the players can change by moving, which makes it the only
## one that is part of the game rather than beside it.
func _channels() -> Array[GSChatChannel]:
	var out: Array[GSChatChannel] = []

	var everyone := GSChatChannel.everyone()
	everyone.id = CH_ALL
	out.append(everyone)

	var team := GSChatChannel.team()
	team.id = CH_TEAM
	out.append(team)

	var near := GSChatChannel.make(CH_NEAR, "Nearby", GSChatChannel.Scope.RADIUS)
	near.prefix = "(near)"
	near.radius = 30.0
	near.colour = Color(0.75, 0.85, 0.70)
	out.append(near)

	var whisper := GSChatChannel.direct()
	whisper.id = CH_WHISPER
	out.append(whisper)

	return out


func _chat_rules() -> GSChatRules:
	var rules := GSChatRules.new()

	rules.max_length = 200
	rules.refuse_over_length = false
	rules.allow_newlines = false
	# Both on, and both for the same reason: a chat line is drawn by a client that may
	# render BBCode, and a player who can write markup can write anything the renderer
	# understands — including something that looks like a server announcement.
	rules.escape_markup = true
	rules.strip_invisible = true
	rules.collapse_whitespace = true

	rules.rate_per_minute = 25
	rules.burst = 4.0
	rules.duplicate_window_sec = 6.0
	rules.duplicate_depth = 3

	# `!` and `/`, which is what twenty years of servers taught everybody's fingers.
	rules.command_prefixes = PackedStringArray(["!", "/"])
	rules.broadcast_unknown_commands = false

	return rules


## gs-server's `player_chat`, intercepted.
##
## [b]Cancelled every time, and the cancel reason is empty on purpose.[/b] The event's
## contract is that a cancelled message is refused and the player told why; here the
## message is not refused at all, it is delivered by somebody else — so a reason would
## put "Message blocked" in front of a player whose line went out perfectly.
func _on_player_chat(event: GSEvent) -> void:
	var session := server.session_by_userid(event.get_int("userid"))

	if session == null:
		return

	var text := event.get_string("text", "")
	var channel: StringName = CH_TEAM if event.get_bool("team_only", false) else CH_ALL

	# A free-for-all has no teams, so a team message would reach the one player whose
	# team number matches — themselves. Falling back is better than refusing: the
	# player pressed the team key and something has to happen.
	if channel == CH_TEAM and game.mode != null and not game.mode.is_team_mode():
		channel = CH_ALL

	var submitted := chat.submit(session.peer_id, channel, text)

	if not submitted.ok:
		# The router refused it — rate, duplicate, gag, length. Its own
		# `message_refused` signal has already fired with the reason; telling the
		# player is gs-server's job because it is the one holding the session.
		server.chat.send_system_to(session, submitted.error.message)

	event.cancel("")


## What the router calls to put one line in front of some peers.
##
## [b]The router's own wire, unflattened.[/b] This used to be `describe()` handed to
## `send_system_to`, which made every line a player typed a SYSTEM line whose text happened
## to start with their name — drawn as "[Server]: WhoZ: hello", and pushed onto the HUD's
## centre notice with the server's announcements. The client's `GSChatClient.receive` reads
## this form and keeps the speaker apart from the text; gs-server's own payload is only its
## fallback, for a server running without gs-chat.
func _send_chat(wire: Dictionary, recipients: PackedInt32Array) -> void:
	if not GSChatMessage.from_dictionary(wire).ok:
		return

	for peer in recipients:
		_send_wire(server.session_of(peer), wire)


## One gs-chat line to one session, if it can still be reached.
##
## The same reachability test as `GSChatManager._can_reach`: a session the server has not
## yet noticed leaving is still active, and an RPC at a peer that is gone prints an engine
## error per line.
func _send_wire(session: GSClientSession, wire: Dictionary) -> void:
	if session == null or not session.is_active():
		return
	var mp := server.multiplayer
	if mp == null or mp.multiplayer_peer == null or not Array(mp.get_peers()).has(session.peer_id):
		return

	server.send_kind(session.peer_id, GSEnvelope.CHAT_LINE, wire, GSEnvelope.Lane.EVENT)


func _playing_peers() -> PackedInt32Array:
	var out := PackedInt32Array()

	for session in server.playing_sessions():
		out.append(session.peer_id)

	return out


func _on_message_accepted(
	message: GSChatMessage, _recipients: PackedInt32Array
) -> void:
	said.emit(message.sender_peer, message)


func _on_command_entered(
	peer: int, command: String, args: PackedStringArray, _raw: String
) -> void:
	command_entered.emit(peer, command, args)


## Tells the router the game handled a command, so it is not broadcast as chat.
##
## Also latches for the `player_command` path, where there is no router message to
## claim — the handler runs inside the event and what "claimed" means there is
## "cancel the event so gs-server does not also look it up".
func claim_command() -> void:
	_command_claimed = true

	if chat != null:
		chat.claim_command()


## A `!command` from gs-server's chat manager, before it reaches the console.
func _on_player_command(event: GSEvent) -> void:
	var session := event.get_session()

	if session == null:
		return

	_command_claimed = false

	var raw_args: Array = event.data.get("args", [])
	var args := PackedStringArray()

	for arg in raw_args:
		args.append(str(arg))

	command_entered.emit(session.peer_id, event.get_string("command"), args)

	# Only what the game actually took. Anything else goes on to the console exactly as
	# it did before, which is what keeps `!kick` and every other gs-server command
	# working — and keeps the "do not confirm which commands exist" answer for the rest.
	if _command_claimed:
		event.cancel("handled by the game", CHANNEL)


## A line from the server to everybody.
func announce(text: String) -> void:
	if chat != null:
		chat.announce(text, CH_ALL)


## A line from the server to one player.
func notice(peer: int, text: String) -> void:
	if chat != null:
		chat.notice(peer, text, CH_ALL)


# --- Voice -----------------------------------------------------------------

func _build_voice() -> GSResult:
	voice = GSVoiceRouter.new()
	voice.name = "Voice"
	voice.config = GSVoiceConfig.new()
	voice.default_channel = GSVoiceRouter.Channel.PROXIMITY
	voice.proximity_range = voice_range
	voice.max_bytes_per_second = 16384

	# One peer at a time, and the loop is inside the router where it can be seen.
	voice.send_fn = func(peer: int, bytes: PackedByteArray) -> void:
		if link != null:
			link.send_voice(peer, bytes)

	voice.team_fn = func(peer: int) -> StringName:
		var player := _player_of(peer)
		return StringName(str(player.team)) if player != null else &"0"

	voice.position_fn = func(peer: int) -> Vector3:
		var player := _player_of(peer)
		return player.controller.state.position if player != null else Vector3.ZERO

	add_child(voice)

	return GSResult.success(voice)


## Where a client's captured audio arrives. Pointed at by the bridge.
func relay_voice(speaker_peer: int, bytes: PackedByteArray) -> void:
	if voice != null:
		voice.relay(speaker_peer, bytes)


# --- Sessions --------------------------------------------------------------

## A client is in the game. Gives them the chat backlog and lets them be heard.
func add_peer(peer: int) -> void:
	if voice != null:
		voice.add_peer(peer)

	if chat == null:
		return

	# The backlog, which is the difference between joining a conversation and joining
	# a silence. gs-chat keeps it per channel and only for channels that asked.
	var session := server.session_of(peer)

	if session != null:
		for row in chat.backlog_for(peer):
			if row is Dictionary and (GSChatClient.is_policy(row) or GSChatMessage.from_dictionary(row).ok):
				_send_wire(session, row)

	chat.join_notice(peer, CH_ALL)


func remove_peer(peer: int) -> void:
	if chat != null:
		chat.leave_notice(peer, CH_ALL)
		# Its rate window, its duplicate history and its silence timer. Without this a
		# server that has been up for a week holds a row per peer that ever connected.
		chat.forget(peer)

	if voice != null:
		voice.remove_peer(peer)


# --- Admission -------------------------------------------------------------

## Whether a session may join, by gs-moderation's records.
##
## Both halves: the person and the address. A ban on an address that the person can
## walk round by reconnecting is not a ban, and one on a person who can change address
## is not either.
func check_admission(session: GSClientSession) -> GSResult:
	if moderation == null or session == null:
		return GSResult.success(null)

	return moderation.check_admission(session.uid(), session.address)


func _player_of(peer: int) -> FcPlayer:
	var session := server.session_of(peer)
	return game.player_for(session.userid) if session != null else null


func describe() -> Dictionary:
	return {
		"chat": chat.describe() if chat != null else {},
		"voice": voice.describe() if voice != null else {},
		"moderation": moderation.describe() if moderation != null else {},
		"mod_tools": mod_tools.describe() if mod_tools != null else {},
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()

	if chat != null:
		out.append_array(chat.describe_lines())

	if voice != null:
		out.append_array(voice.describe_lines())

	if moderation != null:
		out.append_array(moderation.describe_lines())

	if mod_tools != null:
		out.append_array(mod_tools.describe_lines())

	return out


## What this server accepts, for the site's `/` menu.
##
## Built at the relay's OWN source rather than at "chat", because the two answer different
## questions: a relay configured as RCON reaches everything RCON reaches, and a menu built
## from `chat_allowed` alone would hide an operator's whole toolbox from a deployment that
## deliberately made their site admins remote administrators -- or, the other way round,
## offer a records server's map change to somebody whose every attempt is refused.
##
## A method rather than a lambda because the relay re-reads it on every publish: the table
## changes when a module loads, and a callable that closed over a list would publish the
## table as it was at boot, for ever.
func _relay_command_document() -> Array[Dictionary]:
	if server == null or server.console == null:
		return []
	return server.console.command_document(relay_config.command_source as GSCmdContext.Source)

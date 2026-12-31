extends "fc_net_bridge_world.gd"

var _wire_log: Script = GSLog
var _wire_clip: Script = GSKillViewClip
var _wire_content: Script = FcContent

const KillPov := preload("fc_kill_pov.gd")
const FcAttach := preload("fc_attach.gd")
const FcLinkRtt := preload("fc_link_rtt.gd")


const FcNpcs := preload("fc_npcs.gd")
const FcRequest := preload("fc_request.gd")

## Joins [FcGame] to a [GSNetManager]. The netcode seam, and the only file in game-fatal-contact that names both.


## Commands in every input packet: this tick's and the four before it, so a packet lost costs the server no tick unless four more after it are lost too. See [method encode_input].
const INPUT_COPIES := 5


## Input packets taken, per peer. Server side; what `fc_net` reads to tell one client's lossy uplink from another's.
var inputs_from: Dictionary = {}


## Debug: print every [method remote_feet] answer near a contact (netchaos `NC_SOLID_TRACE=1`).
static var solid_trace := false
## Who sees the others elsewhere than now, and which of them a client can have near ([code]GSSimFcFeet[/code]).
var _feet: RefCounted = FcSideLoops.make_native(&"GSSimFcFeet", &"lags")


## [code]func(bytes: PackedByteArray) -> void[/code]. Where a received voice frame goes on a client. [FcClient] points it at `GSVoiceManager.receive`.
var voice_in_fn: Callable = Callable()


## [code]func(speaker_peer: int, bytes: PackedByteArray) -> void[/code]. Where a client's captured audio goes on a server. [FcServices] points it at
## `GSVoiceRouter.relay`.
var voice_relay_fn: Callable = Callable()


## [code]func(payload: Dictionary) -> void[/code]. A map-change announcement, client side. [FcClient] points it at `GSMapSyncClient.handle`.
var map_in_fn: Callable = Callable()


## [code]func(peer: int, payload: Dictionary) -> void[/code]. A client's map progress
## or readiness, server side. [FcModule] points it at `GSMapSyncHost.handle`.
var map_report_fn: Callable = Callable()


## How the client learns its round-trip time, in milliseconds. [b]Nothing in gs-net writes an RTT
## sample, and the clock needs one.[/b] Without it the input lead is a guess, and on a link past
## about 30 ms every input arrives after its tick and is discarded as late.
var rtt_source: Callable = Callable()


## A client link's round trip in milliseconds, ENet's own measurement or else the heartbeat
## ping; 0 while neither knows. Why it is not just `ping_ms`: see FcLinkRtt.
static func link_rtt_ms(link: Node) -> float:
	return FcLinkRtt.rtt_ms(link)


## Whether this end has had its HELLO. Client side.
var _hello: Dictionary = {}


## Emitted on a client when HELLO arrives, with what it said.
signal hello_received(info: Dictionary)


## Emitted on a client for anything the server wants shown as text.
signal notice_received(text: String)


## Emitted on a client for the map vote: a cue to play and a countdown second, from
## [method FcEvents.read_vote].
signal vote_received(info: Dictionary)


## Emitted on a client when the server reports a kill.
signal kill_received(info: Dictionary)


## Emitted on a client when the match state or clock changes.
signal match_received(info: Dictionary)


## Emitted on a client when its own damage landed: [method FcEvents.read_hit].
signal hit_received(info: Dictionary)


## Emitted on a client when the server sent the replay of its killer's view: [method GSKillViewClip.unpack].
signal killview_received(clip: Dictionary, info: Dictionary)


## Emitted on a client for every kill's medals and points: [method FcEvents.read_award].
signal award_received(info: Dictionary)


## Emitted on a client for every head stomp: [method FcEvents.read_stomp].
signal stomp_received(info: Dictionary)


## A smoke cloud, fire zone or blind from a utility grenade, as [method FcEvents.read_grenade_fx] reads it.
signal grenade_fx_received(info: Dictionary)


## Binds a game and a manager to each other.
func attach(p_game: FcGame, p_net: GSNetManager) -> GSResult:
	if p_game == null or p_net == null:
		return GSResult.fail(GSError.CODE_INVALID, "A bridge needs both halves.")

	if p_game.is_authority != p_net.is_server:
		# Silent and unplayable either way: a client that resolves its own hits, or a server that resolves none.
		return GSResult.fail(
			GSError.CODE_STATE,
			"The game and the manager disagree about who is authoritative.",
			"game.is_authority=%s, net.is_server=%s"
				% [p_game.is_authority, p_net.is_server]
		)

	game = p_game
	net = p_net

	net.send_fn = _send_native.packet.bind(self)
	# Registered on BOTH ends in the same order: `seal` derives wire ids and the schema hash
	# from the type names, and a type on one end only means the peers disagree on connect.
	var event := net.messages.register(
		FcEvent.NAME,
		FcEvent,
		GSNetMessage.Delivery.RELIABLE,
		GSNetMessage.Direction.TO_CLIENT
	)

	if not event.ok:
		return event

	var request := net.messages.register(
		FcRequest.NAME,
		FcRequest,
		GSNetMessage.Delivery.RELIABLE,
		GSNetMessage.Direction.TO_SERVER
	)

	if not request.ok:
		return request

	net.messages.on(FcEvent.NAME, _on_event)
	net.messages.on(FcRequest.NAME, _on_request)

	game.remote_feet_fn = remote_feet
	_feet.watch(self, null)
	game.remote_lags_fn = Callable(_feet, &"lags")
	if net.is_server:
		game.shot_feet_fn = shot_feet
		game.shot_crouch_fn = shot_crouch
		# Server toys leave the registry before their nodes go; a client's mirrors stay registered.
		game.toys_clearing.connect(_release_toys)
		game.toys_built.connect(_register_toys)
		if game.toys != null:
			_register_toys()
	else:
		game.toys_clearing.connect(_unpair_toys)
		game.toys_built.connect(_pair_pending_toys)
	_props_net.attach(game)

	if net.is_server:
		game.player_killed.connect(_on_player_killed)
		game.match_state_changed.connect(_on_match_state_changed)
		game.movement_rules_changed.connect(_on_movement_rules_changed)
		game.jail_changed.connect(_on_jail_changed)
		game.hit_confirmed.connect(_on_hit_confirmed)
		game.medals_awarded.connect(_on_medals_awarded)
		game.stomped.connect(_on_stomped)

	return GSResult.success(self)


## Creates the RPC surface under [param parent]. Separate from [method attach] because the parent differs by end and deployment: on a server the [GSServer] node, on a client the [GSClientLink],
## in the headless suite a bare [Node] with a loopback in place of a socket. All three must be NAMED the same, because the name is the routing.
func open_link(parent: Node) -> FcNetLink:
	link = FcNetLink.attached_to(parent, self, net != null and net.is_server)
	# Through GSGameLink, not a bare add_child: the link sits under the server node (the
	# route is by path), so nothing frees it when this bridge's module unloads, and the next
	# load's link would be renamed `@Node@n` and every RPC to a client lost.
	GSGameLink.attach(link, parent, self, FcNetLink.NODE_NAME)
	return link


## Takes a bot out, told to everybody as a leave.
func remove_bot(session_id: int) -> void:
	if not _bot_minds.has(session_id):
		return

	_bot_minds.erase(session_id)
	FcBots.forget(game, session_id)
	if killview != null:
		killview.forget(session_id)
	var behaviour: FcPlayerNet = _behaviours.get(session_id)
	_behaviours.erase(session_id)

	if net != null and net.is_server:
		send_event(0, FcEvents.Kind.LEAVE, FcEvents.write_leave(session_id))
		var identity := behaviour.player.get_node_or_null(^"Identity") as GSNetIdentity if behaviour != null and behaviour.player != null else null
		if identity != null and identity.net_id > 0:
			net.registry.unregister(identity.net_id)

	game.remove_player(session_id)


## A launch the server announced, flown here as a copy. Client side.
func _mirror_launch(launch: Dictionary) -> void:
	if game == null or game.projectiles == null:
		return

	var id := FcContent.weapon_at(int(launch["weapon"]))
	game.projectiles.launch(FcEvents.spawn_from_launch(launch, id))

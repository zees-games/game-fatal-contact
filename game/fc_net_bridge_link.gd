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


## The older snapshot tick [param mover]'s view of [param tick] is read from, aged for a repeated command (see
## [method remote_feet]); -1 when its command named none.
func _view_older(mover: FcPlayerNet, tick: int, lag: float) -> int:
	return _feet.older(mover, tick, lag)


## Where [param other_id] stands for [param mover_id]'s movement on [param tick]: where the
## mover's client drew them, the command's view lag behind ([method FcGame.collision_lag]),
## the same on both ends. Null is now: no lag sent (a bot), compensation off, or past a teleport.
func remote_feet(other_id: int, mover_id: int, tick: int) -> Variant:
	return _feet.remote_feet(other_id, mover_id, tick)


## Where [param other_id] stood on [param shooter_id]'s screen for a hitscan shot rewound to [param view_tick], as the client drew it: across the target's own sample pair when the firing command named one
## (FcNetCommand.view_targets: blended, or run on past the newer as the client extrapolates), else across the room's pair, else null for the ring. Each answer is counted in [member FcGame.shot_rewind_counts];
## a pair wider than `sv_shot_bracket_max_span`, or one that does not hold the view tick, is refused and counted: a client may pick its samples, never far-apart ones.
func shot_feet(other_id: int, shooter_id: int, view_tick: float) -> Variant:
	var source := _shot_source(other_id, shooter_id, view_tick, true)
	if source.is_empty():
		return null
	var older: int = source[1]
	var newer: int = source[2]
	var wire := _position_wire(other_id)
	var ease: Vector3 = source[4] if source.size() > 4 else Vector3.ZERO
	if source[0] != &"target_ahead":
		var at: Variant = game.unlag_position_between(other_id, older, newer, source[3], wire)
		return at + ease if at != null else null
	var a: Variant = game.unlag_position_at(other_id, float(older))
	var b: Variant = game.unlag_position_at(other_id, float(newer))
	if a == null or b == null:
		return null
	if wire.is_valid():
		a = wire.call(a)
		b = wire.call(b)
	# The client's extrapolation (GSNetInterpolator._continue): the line through its two newest samples of this target.
	return (b as Vector3) + ((b as Vector3) - (a as Vector3)) / float(newer - older) * (float(source[3]) - float(newer)) + ease

## [param other_id]'s crouch as [method shot_feet] stands the feet (the client blends the crouch between the same two samples, and holds the newer's when it runs ahead); -1, for the ring, when [method shot_feet] gives null.
func shot_crouch(other_id: int, shooter_id: int, view_tick: float) -> float:
	var source := _shot_source(other_id, shooter_id, view_tick, false)
	if source.is_empty():
		return -1.0
	return game.unlag_crouch_between(other_id, source[1], source[2], source[3])

## `[kind, older, newer, at]` for a shot of [param shooter_id] at [param other_id] seen at [param view_tick]: kind is target, target_ahead or target_held (the target's own pair), or bracket (the room's); empty for the ring.
## With [param count], the answer goes into [member FcGame.shot_rewind_counts] ([method FcGame._unlag_rewind] counts the ring).
func _shot_source(other_id: int, shooter_id: int, view_tick: float, count: bool) -> Array:
	var shooter: FcPlayerNet = _behaviours.get(shooter_id)
	shot_ring_why = ""
	if shooter == null or game == null or shooter.last_view_tick < 0:
		shot_ring_why = "no view"
		return []
	var max_span := game.shot_bracket_max_span
	if not shooter.last_view_targets.is_empty():
		var other: FcPlayerNet = _behaviours.get(other_id)
		var named: Variant = shooter.last_view_targets.get(other.identity.net_id, null) if other != null and other.identity != null else null
		# Without the tick the pairs were drawn against, a repeated command's pairs no longer name the frame the
		# shot is traced at; with it ([member FcPlayerNet.last_view_base]) the shot rewinds to that frame and they do.
		if named != null and shooter.last_view_base < 0 and shooter.last_view_targets_tick != shooter.last_view_tick:
			_count_shot(&"held", count)
		elif named != null:
			var own := _target_source(named[0], view_tick, max_span, count)
			if own.is_empty():
				shot_ring_why = "own pair %s refused at view %s" % [str(named[0]), str(view_tick)]
			else:
				own.append(_judged_ease(named[1], count))
				if count and game.shot_debug and own[0] != &"target":
					game.note_shot_ahead(other_id, shooter, named[0], view_tick, own[0])
			return own
	if shooter.last_view_back < 0:
		shot_ring_why = "no pair sent"
		return []
	var span := shooter.last_view_span
	# The bracket is relative to the tick the client measured it for, not the tick the server applied it on: a late
	# or repeated command applied on a later tick would otherwise slide the pair, and the rewind with it, forward.
	var base := shooter.last_view_base if shooter.last_view_base >= 0 else shooter.last_view_tick
	var older := base - shooter.last_view_back
	if span < 0 or (max_span > 0 and span > max_span):
		_count_shot(&"refused_span", count)
		return []
	# The view lag goes up in quarter ticks: a drawn tick on a bracket's end rounds up to an eighth past it.
	# Before the older end by up to a stalled frame's tick ([constant SHOT_STALL_TICKS]): clamped onto it, as drawn.
	if view_tick < float(older) - SHOT_STALL_TICKS - SHOT_BRACKET_SLACK or view_tick > float(older + span) + SHOT_BRACKET_SLACK:
		shot_ring_why = "view %s outside %d..%d (command %d, applied %d, base %d)" % [str(view_tick), older, older + span,
			shooter.last_view_targets_tick, shooter.last_view_tick, base]
		return []
	_count_shot(&"bracket", count)
	return [&"bracket", older, older + span, clampf(view_tick, float(older), float(older + span))]


## Between the snapshot ticks [param older] and older + [param span] when the command named them
## (-1 for none), else at [param view_tick] as the ring or buffer has it.
func _remote_feet_at(other_id: int, view_tick: float, older: int, span: int) -> Variant:
	return _feet.at(other_id, view_tick, older, span)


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

extends "fc_net_bridge_late.gd"

const FcContent := preload("fc_content.gd")
const FcShotTargets := preload("fc_shot_targets.gd")

## Bytes [method GSNetManager.encode_ack] produces, and the prefix of every input
## packet. Fixed width, so the command that follows starts at a known offset.
const ACK_BYTES := 4

## Microseconds of event handling a frame may spend before later events wait a frame; 0 handles each on arrival.
var event_budget_usec := 0

var _shot_targets := FcShotTargets.new()
## Takes what the server sends: the round trip, `cl_perf`'s replay count and the events past a frame's budget.
var _inbox: Object = _make_inbox()

static func _make_inbox() -> Object:
	var native := FcSideLoops.make_native(&"GSSimFcInbox", &"snapshot")
	if native != null:
		native.setup(FcFrameProbe, GSResult)
	return native


# --- Bots ------------------------------------------------------------------


## The bots in the game, oldest first.
func bot_ids() -> Array[int]:
	var out: Array[int] = []
	for id in _bot_minds.keys():
		out.append(int(id))
	out.sort()
	return out


## One client tick: record the local command, predict, reconcile.
##
## The command is recorded into the behaviour and into the manager's input history
## before predicting, because reconciliation replays that history — an input the
## buffer never saw is a tick the replay cannot reproduce, and the correction is then
## measured against a state the server never computed.
# native-twin: GSSimFcClientTick.tick
func client_tick(tick: int, move: GSFpsCommand, fire: GSWeaponCommand) -> void:
	_client_native.tick(self, tick, move, fire)


## What a networked client's tick runs in; the scripts it reads are handed over once.
static var _client_native: Object = _make_client_native()

static func _make_client_native() -> Object:
	var native := FcSideLoops.make_native(&"GSSimFcClientTick", &"tick")
	if native != null:
		native.setup(FcFrameProbe, GSFrameCost, FcNetCommand, FcPlayer, FcContent)
	return native


## Applies a snapshot. Client side.
##
## [b]Reconciliation is [GSNetManager]'s, not this file's.[/b]
## [method GSNetManager.receive_snapshot] already routes a predicted entity's state to
## [method GSNetPredictor.reconcile] rather than applying it — applying it directly would
## undo everything predicted since — and acknowledges the inputs that state covers.
##
## A second pass here once replayed inputs twice: [method GSNetPredictor.correction_rate] read
## [b]0.500[/b] with it and [b]0.032[/b] without, though the client still converged.
# native-twin: GSSimFcInbox.snapshot
func receive_snapshot(payload: PackedByteArray) -> GSResult:
	return _inbox.snapshot(self, payload) if _inbox != null else _no_inbox()


func _no_inbox() -> GSResult:
	return GSResult.fail(GSError.CODE_STATE, "GameSpice Sim is missing or too old.")


# --- The client-to-server channel ------------------------------------------

## An input packet, with the snapshot acknowledgement in front of it.
##
## [b]gs-net does not send either of these for you.[/b] It owns no client-to-server
## channel — inventing one would need a second socket or make every payload ambiguous
## with a message — so the four bytes of acknowledgement ride inside the input packet
## a host already sends every tick. Wiring it is what makes a property lost to a
## dropped packet get re-sent instead of sitting at a stale value until it happens to
## change again; a game that skips it still works, and a player's health is then
## whatever the last packet that arrived said.
##
## The acknowledgement goes first because it is fixed width. A bit-packed command is
## not, so a reader that had to skip it would need to decode it to know where it ends.
##
## [b]And the command rides with the two before it.[/b] An input is unreliable and a lost
## one is a tick the server simulates on the previous command -- with the view turning,
## a different command -- so the client is corrected for something it did right. Through a
## real UDP relay in front of an ENet server (`headless_lossy`), one copy: the server had a
## moving player's command for 80% of its ticks at 20% loss and 94% at 5%, and corrected
## his prediction on 9% of snapshots; three copies: 99-100% and under 3%. WebSocket never
## loses one, which is why nothing had seen it. The copies come out of the client's own
## replay history, so they are exactly what it predicted with, and the server skips the
## ones it has already simulated.
# native-twin: GSSimFcClientTick.encode
func encode_input(tick: int, move: GSFpsCommand, fire: GSWeaponCommand) -> PackedByteArray:
	return _client_native.encode(self, tick, move, fire)


## gs-sim's [code]GSSimInputBatch[/code]: keeps the commands and the taps, and packs the packet. The game needs it.
##
## The client's own taps (the command the trigger went down on), oldest first, sent again in front of every packet's
## copies until the server could no longer fire them ([constant LATE_FIRE_MAX_TICKS] old, or the shot rewind's window). Five copies of a tick are
## five packets; when all five are lost, or a stall sends the next packet after they are out of the window, the tap
## the client drew never reached the server. The server keeps the first copy of each tick it sees
## ([code]GSSimFcLateFires.note[/code] and the input buffer both skip a tick already seen), so a resend fires nothing twice.
var _input_batch: Object = ClassDB.instantiate(&"GSSimInputBatch")
## The most taps one packet carries: the batch's four-bit count less the copies.
const RESENT_TAPS_MAX := 15 - INPUT_COPIES


## What the last command said of the view, written by gs-sim for a tick's first command: its lag in quarter ticks, the pair
## as ticks back and a span, the tick its shot is traced at, and the targets the last shot named.
var _lag_for_q := -1
var _back_for := -1
var _span_for := 0
var _shot_render_for := -1.0
var _targets_for: Array = []
var _own_command: Object = ClassDB.instantiate(&"GSSimFcOwnCommand")


var _drawn_tick := -1.0
var _drawn_received := -1
## The newest snapshot tick the interpolator held when that frame was drawn.
var _drawn_newest := -1
var _feet_asked: Object = null


static var _draw_native: Object = FcSideLoops.make_native(&"GSSimFcClientLoop", &"draw_frame")

## Draws the remote entities for this frame ([method GSNetManager.interpolate_frame]) and keeps
## the render tick it drew at, which the next command's view lag is measured from. The client's loop
## does the same itself; [param alpha] as there, under 0 the clock's own.
# native-twin: GSSimFcClientLoop.draw_frame
func draw_frame(alpha: float = -1.0) -> void:
	_draw_native.draw_frame(self, alpha)


## A new interpolator: the hulls near a body read the draws it keeps.
# hot-script: hook once per interpolator
func _bind_feet() -> void:
	_feet_asked = net.interpolator
	if net.is_server or game == null:
		return
	_feet.watch(self, _feet_asked)
	game.hull_near = _feet


## The render tick [method GSNetManager.interpolate_frame] draws remote entities at for
## [param alpha], the same arithmetic; -1 when it draws nothing.
func drawn_tick(alpha: float) -> float:
	if net == null or net.is_server or net.interpolator == null or not net.clock.is_synced():
		return -1.0
	return float(net.clock.received_tick()) + clampf(alpha, -1.0, 2.0) + net.clock.receive_slip() \
		- net.interpolator.delay_ticks()


## Takes one of those packets. Server side.
##
## The acknowledgement is applied even when the command is refused: they are
## independent claims, and a duplicate or late input says nothing about which
## snapshots arrived.
# native-twin: GSSimFcReceive.take
func receive_input(peer_id: int, payload: PackedByteArray) -> GSResult:
	return _receive_native.take(self, peer_id, payload, ACK_BYTES)


## Inputs gs-net dropped unconsumed from [param buffer] past its capacity; said while shots are debugged.
func overflowed(peer_id: int, dropped: int, buffer: GSNetInput.Buffer) -> void:
	if game != null and game.shot_debug:
		GSLog.warn(game.CHANNEL, "shot debug input overflow", {"peer": peer_id, "dropped": dropped,
			"total": int(buffer.get(&"overflow_count")), "capacity": buffer.capacity, "consumed": buffer.last_consumed_tick(), "taps_queued": overflow_fires_queued})


# --- Events and requests ---------------------------------------------------
#
# Everything the server tells a client that is not a snapshot, and everything a client
# asks for. Both ride one message type with a kind inside it — see [FcEvent] — so
# adding one is not a wire-id change on two separately-built programs.


## Releases what `cl_latency_baseline` is holding. A client drives its own clock (`auto_tick` off), so gs-net's own step never runs and held snapshots would wait for ever; call it once a frame.
# native-twin: GSSimFcClientTick.release
func advance_latency(delta: float) -> void:
	_client_native.release(self, delta)


## Sends one input command to the server, through `cl_latency_baseline` when it is on (the link's RPC is not gs-net's send path).
# native-twin: GSSimFcClientTick.send
func send_input(tick: int, move: GSFpsCommand, fire: GSWeaponCommand) -> void:
	_client_native.send(self, tick, move, fire)


# --- Monsters ----------------------------------------------------------------


## How many monsters this end replicates or draws.
func monster_count() -> int:
	return _monster_nets.size() if net != null and net.is_server else _monster_mirrors.size()


## Tells every ready peer where the match is. Server side.
func announce_match_state() -> void:
	_send_match_state(0)


## An extend raised the match's score limit: everybody's HUD shows it, and a late joiner
## would otherwise be told the one the match started with.
func note_score_limit_changed() -> void:
	if net != null and net.is_server:
		_send_match_state(0)


## An event arrived. Client side.
##
## Through `GSNetManager.receive` rather than straight to the registry: that is where
## the payload cap, the per-peer rate limit and the direction check live, and a bridge
## that decoded for itself would be a second entry point with none of them.
##
## With [member event_budget_usec] set, events past a frame's budget wait for the next frame, in
## arrival order (a join backlog of 32 players and the arming was one 300 ms frame on staging02).
# native-twin: GSSimFcInbox.event
func receive_event(payload: PackedByteArray) -> GSResult:
	return _inbox.event(self, payload) if _inbox != null else _no_inbox()


## Events [method receive_event] holds for a later frame.
func events_waiting() -> int:
	return _inbox.waiting() if _inbox != null else 0


## A request arrived. Server side.
func receive_request(peer_id: int, payload: PackedByteArray) -> GSResult:
	if net == null:
		return GSResult.fail(GSError.CODE_STATE, "No manager.")

	_heard(peer_id)
	return net.receive(payload, peer_id)


## A relayed voice frame arrived. Client side.
## Not through [GSNetManager]: a voice frame is an opaque codec blob, and the replication
## schema must not change with the codec. Handled by [member voice_in_fn].
func receive_voice(payload: PackedByteArray) -> GSResult:
	if not voice_in_fn.is_valid():
		return GSResult.fail(GSError.CODE_STATE, "Nothing here plays voice.")

	voice_in_fn.call(payload)
	return GSResult.success(payload.size())


## A client's captured audio arrived. Server side.
##
## The speaker is [param peer_id] as the transport reported it, never read from the payload,
## or a client could put words in anybody's mouth.
func receive_voice_frame(peer_id: int, payload: PackedByteArray) -> GSResult:
	if not voice_relay_fn.is_valid():
		return GSResult.fail(GSError.CODE_STATE, "This end does not relay voice.")

	voice_relay_fn.call(peer_id, payload)
	return GSResult.success(payload.size())


## A gs-map announcement arrived. Client side.
func receive_map(payload: Dictionary) -> GSResult:
	if not map_in_fn.is_valid():
		return GSResult.fail(GSError.CODE_STATE, "This end does not follow maps.")

	map_in_fn.call(payload)
	return GSResult.success(payload.size())


## A client's map progress or readiness arrived. Server side.
func receive_map_report(peer_id: int, payload: Dictionary) -> GSResult:
	if not map_report_fn.is_valid():
		return GSResult.fail(GSError.CODE_STATE, "This end does not host maps.")

	map_report_fn.call(peer_id, payload)
	return GSResult.success(payload.size())


func describe() -> Dictionary:
	return {
		"players": _behaviours.size(),
		"peers": _players_by_peer.size(),
		"tick": _tick,
		"ticked_for": _game_ticked_for,
		"inputs_from": inputs_from,
		"events_waiting": events_waiting(),
	}


func behaviour_for(session_id: int) -> FcPlayerNet:
	return _behaviours.get(session_id)


## Adds a server-side bot called [param display_name]. Its session id, or 0 if the game
## refused it.
func add_bot(display_name: String) -> int:
	if net == null or not net.is_server:
		return 0

	_next_bot += 1
	var session_id := BOT_SESSION_BASE + _next_bot
	var added := game.add_player(session_id, display_name)

	if not added.ok:
		return 0

	var player := added.value as FcPlayer
	player.set_meta(&"bot", true)

	# Owned by the server (peer 0): nobody predicts it, every client mirrors it.
	var identity := _build_identity(player, 0)
	var registered := net.registry.register(identity, 0, net.clock.tick, net.config)

	if not registered.ok:
		_behaviours.erase(session_id)
		game.remove_player(session_id)
		return 0

	var mind := FcBots.Mind.new()
	mind.seed = session_id
	_bot_minds[session_id] = mind
	var bot_world := FcBots.world_for(game)
	bot_world.warm()
	# The persona profiles load once, here as the bot joins: on its first tick they were 32 ms of tick 1.
	var _pool := bot_world.personas_for(FcBots.personas_mode)

	var payload := join_payload(session_id)
	player_announced.emit(payload)
	send_event(0, FcEvents.Kind.JOIN, payload)
	return session_id

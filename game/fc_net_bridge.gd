extends "fc_net_bridge_late.gd"

const FcShotTargets := preload("fc_shot_targets.gd")

## Bytes [method GSNetManager.encode_ack] produces, and the prefix of every input
## packet. Fixed width, so the command that follows starts at a known offset.
const ACK_BYTES := 4

## Microseconds of event handling a frame may spend before later events wait a frame; 0 handles each on arrival.
var event_budget_usec := 0
var _bridge_result: Script = GSResult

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
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func bot_ids() -> Array[int]:
	var out: Array[int] = []
	for id in _bot_minds.keys():
		out.append(int(id))
	out.sort()
	return out


## What a networked client's tick runs in; the scripts it reads are handed over once.
var _client_native: Object = _make_client_native()

static func _make_client_native() -> Object:
	var native := FcSideLoops.make_native(&"GSSimFcClientTick", &"tick")
	if native != null:
		native.setup(FcFrameProbe, GSFrameCost, FcNetCommand, FcPlayer, FcContent)
	return native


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


## How many monsters this end replicates or draws.
func monster_count() -> int:
	return _monster_nets.size() if net != null and net.is_server else _monster_mirrors.size()


## An extend raised the match's score limit: everybody's HUD shows it, and a late joiner
## would otherwise be told the one the match started with.
func note_score_limit_changed() -> void:
	if net != null and net.is_server:
		_send_match_state(0)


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
	var registered: GSResult = net.registry.register(identity, 0, net.clock.tick, net.config)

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

extends "fc_net_bridge_late.gd"

const FcHullNear := preload("fc_hull_near.gd")
const FcShotTargets := preload("fc_shot_targets.gd")

## Bytes [method GSNetManager.encode_ack] produces, and the prefix of every input
## packet. Fixed width, so the command that follows starts at a known offset.
const ACK_BYTES := 4

## Microseconds of event handling a frame may spend before later events wait a frame; 0 handles each on arrival.
var event_budget_usec := 0

var _shot_targets := FcShotTargets.new()
var _events_waiting: Array[PackedByteArray] = []
var _event_frame := -1
var _event_usec := 0
## 1 when gs-net has GSNetManager.snapshot_due(), 0 when not, -1 before the first ask.
var _snapshot_due_api := -1


## Whether the tick being simulated ends in a snapshot (and the history recorded with it):
## gs-net 19's [code]GSNetManager.snapshot_due()[/code]. True on a shell's older gs-net, which
## cannot say: every tick is then pulled, as before. Called by name, so an older gs-net parses.
func snapshot_due() -> bool:
	if net == null:
		return true
	if _snapshot_due_api < 0:
		_snapshot_due_api = 1 if GSAddonApi.build_level("gs_net") >= 19 and net.has_method(&"snapshot_due") else 0
	return _snapshot_due_api == 0 or bool(net.call(&"snapshot_due"))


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
# hot-script: the tick's orchestration; the added call reads the hidden copies, and everyone every 16th tick.
func client_tick(tick: int, move: GSFpsCommand, fire: GSWeaponCommand) -> void:
	_tick = tick

	if net == null or net.is_server:
		return

	# A networked client never calls `game.tick`: spectating is advanced here or not at all (`FcSpectate.client_tick`).
	if game != null and game.spectate != null:
		game.spectate.client_tick(tick)

	# The copies of every rocket and grenade the server announced, flown for drawing.
	# Here for the same reason: nothing else ticks anything on a mirroring client.
	if game != null and game.projectiles != null:
		game.projectiles.tick(net.clock.tick_duration())
	if game != null:
		game.step_bullet_mirrors(float(tick))
	unsent.step(net, _behaviours, net.clock.tick_rate)

	var command := _command_for(tick, move, fire)
	net.local_inputs().push(command)

	var t := Time.get_ticks_usec()
	# The snapshots read since the last tick, reconciled once against the newest, before
	# this tick predicts on top of them (GSNetConfig.reconcile_once_per_frame).
	var replays := probe_replays_before()
	net.flush_reconcile()
	probe_replays_after(replays)
	FcFrameProbe.add(&"reconcile", t)
	t = Time.get_ticks_usec()
	# [b]Through gs-net's predictor, not around it[/b]: it rounds the command as the wire does, remembers the tick, and
	# so skips the replay of a snapshot that agrees.
	net.predict_tick(tick, command)
	FcFrameProbe.add(&"predict", t)
	# After the predict, which rounds the command as the wire does: the copies sent again are the rounded ones.
	_input_batch.push_command(command.native_row(), command.native_targets())


## Applies a snapshot. Client side.
##
## [b]Reconciliation is [GSNetManager]'s, not this file's.[/b]
## [method GSNetManager.receive_snapshot] already routes a predicted entity's state to
## [method GSNetPredictor.reconcile] rather than applying it — applying it directly would
## undo everything predicted since — and acknowledges the inputs that state covers.
##
## A second pass here once replayed inputs twice: [method GSNetPredictor.correction_rate] read
## [b]0.500[/b] with it and [b]0.032[/b] without, though the client still converged.
func receive_snapshot(payload: PackedByteArray) -> GSResult:
	if net == null or net.is_server:
		return GSResult.fail(GSError.CODE_FORBIDDEN, "Only a client receives these.")

	# The one place an RTT sample is written. `GSNetStats` has a median and a
	# mean-absolute-deviation behind it and `receive_snapshot` reads
	# `rtt_percentile(0.5)` on every snapshot to feed the clock — and no caller
	# anywhere in gs-net writes a sample, because gs-net never touches a transport.
	# Without this the clock's input lead omits the flight time and, past about 30 ms
	# of latency, every command arrives after its tick and is discarded as late.
	if rtt_source.is_valid():
		net.stats.note_rtt(float(rtt_source.call()) + net.latency.effective() * 2000.0)

	if not FcFrameProbe.on():
		return net.receive_snapshot(payload)
	var t := Time.get_ticks_usec()
	var replays := probe_replays_before()
	var received := net.receive_snapshot(payload)
	probe_replays_after(replays)
	FcFrameProbe.add(&"snapshot", t)
	return received


## The predictor's reconciliation count, for [method probe_replays_after]; -1 with the probe off.
func probe_replays_before() -> int:
	if not FcFrameProbe.on() or net == null or net.predictor == null:
		return -1
	return net.predictor._replays


## Counts the ticks the reconciliation since [param before] replayed, for `cl_perf`.
func probe_replays_after(before: int) -> void:
	if before >= 0 and net.predictor._replays != before:
		FcFrameProbe.count(&"replay_n", net.predictor._last_replay_ticks)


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
func encode_input(tick: int, move: GSFpsCommand, fire: GSWeaponCommand) -> PackedByteArray:
	var command := _command_for(tick, move, fire)
	var oldest := net.local_inputs().oldest()
	return _input_batch.encode_command(net.encode_ack(), command.native_row(), command.native_targets(),
			oldest.tick if oldest != null else command.tick, PackedInt64Array([INPUT_COPIES, RESENT_TAPS_MAX, late_fire_max_ticks()]))


## gs-sim's [code]GSSimInputBatch[/code]: keeps the commands and the taps, and packs the packet. The game needs it.
##
## The client's own taps (the command the trigger went down on), oldest first, sent again in front of every packet's
## copies until the server could no longer fire them ([method late_fire_max_ticks] old). Five copies of a tick are
## five packets; when all five are lost, or a stall sends the next packet after they are out of the window, the tap
## the client drew never reached the server. The server keeps the first copy of each tick it sees
## ([method _note_late_fires] and the input buffer both skip a tick already seen), so a resend fires nothing twice.
var _input_batch: Object = ClassDB.instantiate(&"GSSimInputBatch")
## The most taps one packet carries: the batch's four-bit count less the copies.
const RESENT_TAPS_MAX := 15 - INPUT_COPIES


var _lag_for_tick := -1
var _lag_for_q := -1
var _back_for := -1
var _span_for := 0
var _render_for := -1.0
## The tick the frame on screen was drawn at, uncapped: where the server traces this tick's shot. Past
## [constant FcGame.COLLISION_LAG_MAX_SEC] it is older than [member _render_for], and the targets' own pairs are chosen here.
var _shot_render_for := -1.0
var _targets_tick := -1
var _targets_for: Array = []


## The command for [param tick], the same whether [method client_tick] or [method encode_input] made
## it: the server keeps the first copy of a tick to arrive, which is usually the encoded one.
func _command_for(tick: int, move: GSFpsCommand, fire: GSWeaponCommand) -> FcNetCommand:
	var command := FcNetCommand.new()
	command.tick = tick
	command.delta = net.clock.tick_duration()
	command.move = move
	command.fire = fire
	# Measured once per tick: a snapshot read between the two calls moved the receive clock,
	# the server kept one lag and the replay used the other, and bumps diverged.
	if tick != _lag_for_tick:
		_lag_for_tick = tick
		_lag_for_q = view_lag_q(tick)
		_back_for = -1
		_span_for = 0
		var lag := game.collision_lag(float(_lag_for_q) * 0.25) if game != null and _lag_for_q >= 0 else -1.0
		_render_for = float(tick) - lag if lag >= 0.0 else -1.0
		_shot_render_for = float(tick) - float(_lag_for_q) * 0.25 if lag >= 0.0 else -1.0
		if lag >= 0.0 and net.interpolator.has_method(&"bracket_at"):
			var pair: Vector2i = net.interpolator.call(&"bracket_at", _render_for)
			if pair.x >= 0 and tick - pair.x < (1 << FcNetCommand.VIEW_BACK_BITS) and pair.y - pair.x < (1 << FcNetCommand.VIEW_SPAN_BITS):
				_back_for = tick - pair.x
				_span_for = pair.y - pair.x
	command.view_lag_q = _lag_for_q
	command.view_back = _back_for
	command.view_span = _span_for
	if _shot_render_for >= 0.0 and fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK):
		if _targets_tick != tick:
			_targets_tick = tick
			# At the shot's view, not the collision's capped one: a client drawing more than the cap behind named pairs
			# the server's view tick sat ticks before, and every target fell to the ring (fc-hitreg-hosted-gd-flaky).
			_targets_for = _view_targets(tick, _shot_render_for, move)
		command.view_targets = _targets_for
	if fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK):
		command.weapon = _local_weapon(tick)
	command.lag_always = game != null and game.body_rules.solid
	return command


## [member FcNetCommand.view_targets] for a firing command at [param tick] drawn at [param render]: each remote player within `cl_shot_view_cone_deg` of [param move]'s aim
## that the interpolator drew across a sample pair of its own other than the room's ([member _back_for], [member _span_for]), or ran on past its newest sample.
func _view_targets(tick: int, render: float, move: GSFpsCommand) -> Array:
	var out: Array = []
	if net.interpolator == null or game == null:
		return out
	var room := Vector2i(tick - _back_for, tick - _back_for + _span_for) if _back_for >= 0 else Vector2i(-1, -1)
	var yaw := deg_to_rad(move.yaw)
	var pitch := deg_to_rad(move.pitch)
	var aim := Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
	var cone := cos(deg_to_rad(game.shot_view_cone_deg)) if game.shot_view_cone_deg > 0.0 else -2.0
	var eye := _local_eye()
	# The frame on screen was drawn before any snapshot read since: its samples, not newer ones.
	var since := net.clock.received_tick() - _drawn_received
	var fresh := _drawn_tick >= 0.0 and since >= 0 and since <= _drawn_fresh_ticks()
	var newest := _drawn_newest if fresh else 1 << 62
	var named: Variant = _shot_targets.ask(net, _behaviours, eye, aim, PackedFloat64Array([tick, cone if eye != Vector3.INF else -2.0, render, newest, fresh, room.x, room.y,
			SHOT_BRACKET_SLACK, net.config.max_extrapolation_sec * float(net.config.tick_rate), FcNetCommand.EASE_PER_M]))
	return named if named is Array else out


## The [member FcNetCommand.weapon] of a firing command at [param tick]: the predicted player's weapon in hand, 0 while a switch is pending (bar a deploy ending at [param tick]; the server's own switch decides then) or with none.
## Read before this tick predicts, like the rest of the command: the weapon the prediction fires with unless the command's own slot starts a switch, which holds it.
func _local_weapon(tick: int) -> int:
	var mine := _own_net()
	var arsenal: GSWeaponArsenal = mine.player.arsenal if mine != null else null
	# A deploy ending on this very tick finishes before the weapon tick fires: that shot is the new weapon's, not "mid-switch".
	if arsenal == null or (arsenal.is_switching() and not (arsenal.has_method(&"in_hand_by") and arsenal.call(&"in_hand_by", tick))):
		return 0
	var def := arsenal.current_def()
	return FcContent.weapon_index(def.id) if def != null else 0


## Where this client's own player's eye is, or [constant Vector3.INF] for none.
func _local_eye() -> Vector3:
	var mine := _own_net()
	return mine.player.global_position + Vector3(0.0, FcPlayer.eye_height(), 0.0) if mine != null else Vector3.INF


## How far behind [param tick] this client is drawing everybody else, in quarter ticks:
## what the server rewinds the other players by when this tick's command fires.
##
## Remote players are drawn at the receive timeline less the interpolation delay
## ([method GSNetManager.interpolate_frame]); this command is for [param tick], ahead of
## the server by the input lead. A shot on it was aimed at players as they were drawn, so
## the difference is the whole of what the server has to undo: the lead, the flight time
## and the interpolation delay. -1 when there is nothing to measure against yet.
func view_lag_q(tick: int) -> int:
	if net == null or net.interpolator == null or not net.clock.is_synced():
		return -1
	var drawn := float(net.clock.received_tick()) - net.interpolator.delay_ticks()
	# The click was aimed at the frame on screen, drawn a fraction into an earlier tick, not at
	# the start of the tick the receive clock has walked on to since: up to a tick of strafe
	# (9 cm at 66 Hz) between the body drawn and the one rewound.
	var since := net.clock.received_tick() - _drawn_received
	if _drawn_tick >= 0.0 and since >= 0 and since <= _drawn_fresh_ticks():
		drawn = _drawn_tick
	return clampi(int(roundf((float(tick) - drawn) * 4.0)), 0, FcNetCommand.MAX_VIEW_LAG_Q)


## How long the receive clock may walk past the last frame drawn before that frame stops being what the player is looking at (a stall, a re-anchor). A
## duration, not a tick count: a slow client (or a host behind its tick) still shows that frame, and measuring the shot against the later receive tick
## rewound the target to where the screen had not yet drawn it.
const DRAWN_FRESH_SEC := 0.25

func _drawn_fresh_ticks() -> int:
	return maxi(4, ceili(DRAWN_FRESH_SEC * float(net.config.tick_rate)))

var _drawn_tick := -1.0
var _drawn_received := -1
## The newest snapshot tick the interpolator held when that frame was drawn.
var _drawn_newest := -1
var _feet_asked: Object = null


## Draws the remote entities for this frame ([method GSNetManager.interpolate_frame]) and keeps
## the render tick it drew at, which the next command's view lag is measured from. The client
## calls this instead of the manager's; [param alpha] as there.
func draw_frame(alpha: float = -1.0) -> void:
	if net == null:
		return
	if alpha < 0.0:
		alpha = net.clock.render_alpha()
	# Laps (free outside a fine recording): the reconcile the manager flushes first, the draw, the feet below.
	var lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	net.flush_reconcile()
	if lap != 0: lap = FcFrameProbe.lap(&"i_recon", lap)
	net.interpolate_frame(alpha)
	if lap != 0: lap = FcFrameProbe.lap(&"i_apply", lap)
	_drawn_tick = -1.0
	if net.interpolator != null and net.clock.is_synced():
		_drawn_received = net.clock.received_tick()
		_drawn_tick = drawn_tick(alpha)
		var timeline: Variant = net.interpolator.get(&"_timeline")
		_drawn_newest = timeline[-1] if timeline is PackedInt32Array and not timeline.is_empty() else -1
		if _feet_asked != net.interpolator:
			_feet_asked = net.interpolator
			var keeps: bool = _feet_asked.has_method(&"keeps_draws") and bool(_feet_asked.call(&"keeps_draws"))  # perf-lint: allow dynamic_call once per interpolator
			if not net.is_server and game != null:
				if game.hull_near == null:
					game.hull_near = FcHullNear.new(_hull_view)
				game.hull_near.bind(_feet_asked if keeps else null, _behaviours)
		if lap != 0: lap = FcFrameProbe.lap(&"i_feet", lap)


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
func receive_input(peer_id: int, payload: PackedByteArray) -> GSResult:
	if net == null or not net.is_server:
		return GSResult.fail(GSError.CODE_FORBIDDEN, "Only the server takes input.")

	if payload.size() <= ACK_BYTES:
		return GSResult.fail(GSError.CODE_PARSE, "Input packet is too short.")

	net.receive_ack_payload(peer_id, payload.slice(0, ACK_BYTES))
	inputs_from[peer_id] = int(inputs_from.get(peer_id, 0)) + 1
	_heard(peer_id)

	var batch := GSNetInput.read_batch(GSNetReader.new(payload.slice(ACK_BYTES)),
		func() -> GSNetInput: return FcNetCommand.new())
	if batch.is_empty():
		return GSResult.fail(GSError.CODE_PARSE, "Input packet carries no command.")

	# One call a packet: the copies of ticks already simulated are skipped rather than counted
	# late, and the arrival lead is measured on the packet's own command only. A resend seen
	# first here was in a lost packet, and measuring it made the client's clock jump under loss.
	var buffer := net.input_buffer_for(peer_id)
	_note_late_fires(peer_id, buffer, batch)
	var overflow_before := _input_overflow(buffer)
	# Only a push that can overflow keeps the commands it may drop (the buffer's own array, copied by reference).
	var before: Array = buffer.since(buffer.last_consumed_tick() + 1) if buffer.size() + batch.size() > buffer.capacity else []
	var pushed := buffer.push_batch(batch)
	# A command dropped unconsumed past the buffer's capacity is a tick, trigger included, the server never simulated: a server
	# stalled 3 s let the client run 132 ticks ahead and the tap the client drew vanished without a "fire refused" line.
	var overflow := _input_overflow(buffer)
	if overflow > overflow_before:
		_note_overflow_fires(peer_id, buffer, before, batch)
	if overflow > overflow_before and game != null and game.shot_debug:
		GSLog.warn(game.CHANNEL, "shot debug input overflow", {"peer": peer_id, "dropped": overflow - overflow_before,
			"total": overflow, "capacity": buffer.capacity, "consumed": buffer.last_consumed_tick(), "taps_queued": overflow_fires_queued})
	return pushed


## The inputs gs-net dropped unconsumed from [param buffer] past its capacity (gs-net 27), or 0 on an older link.
static func _input_overflow(buffer: GSNetInput.Buffer) -> int:
	return int(buffer.get(&"overflow_count")) if &"overflow_count" in buffer else 0


# --- Events and requests ---------------------------------------------------
#
# Everything the server tells a client that is not a snapshot, and everything a client
# asks for. Both ride one message type with a kind inside it — see [FcEvent] — so
# adding one is not a wire-id change on two separately-built programs.


## Releases what `cl_latency_baseline` is holding. A client drives its own clock (`auto_tick` off), so gs-net's own step never runs and held snapshots would wait for ever; call it once a frame.
func advance_latency(delta: float) -> void:
	if net != null and net.latency.busy():
		net.latency.advance(delta)


## Sends one input command to the server, through `cl_latency_baseline` when it is on (the link's RPC is not gs-net's send path).
func send_input(tick: int, move: GSFpsCommand, fire: GSWeaponCommand) -> void:
	if link != null:
		_send_held(link.send_input, encode_input(tick, move, fire))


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
func receive_event(payload: PackedByteArray) -> GSResult:
	if net == null:
		return GSResult.fail(GSError.CODE_STATE, "No manager.")
	if event_budget_usec <= 0:
		return net.receive(payload, 1)
	if not _events_waiting.is_empty() or _event_usec_this_frame() >= event_budget_usec:
		_wait_event(payload)
		return GSResult.success(0)
	return _receive_timed(payload)


## Events [method receive_event] holds for a later frame.
func events_waiting() -> int:
	return _events_waiting.size()


func _event_usec_this_frame() -> int:
	return _event_usec if _event_frame == Engine.get_process_frames() else 0


func _receive_timed(payload: PackedByteArray) -> GSResult:
	var frame := Engine.get_process_frames()
	if _event_frame != frame:
		_event_frame = frame
		_event_usec = 0
	var started := Time.get_ticks_usec()
	var received := net.receive(payload, 1)
	_event_usec += Time.get_ticks_usec() - started
	return received


func _wait_event(payload: PackedByteArray) -> void:
	_events_waiting.append(payload)
	if is_inside_tree() and not get_tree().process_frame.is_connected(_drain_events):
		get_tree().process_frame.connect(_drain_events)


## On process_frame, after the frame's poll: what the poll's events left of the budget goes to the oldest waiting.
func _drain_events() -> void:
	while not _events_waiting.is_empty() and net != null and _event_usec_this_frame() < event_budget_usec:
		var _received := _receive_timed(_events_waiting.pop_front())
	if _events_waiting.is_empty() or net == null:
		_events_waiting.clear()
		get_tree().process_frame.disconnect(_drain_events)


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
		"events_waiting": _events_waiting.size(),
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


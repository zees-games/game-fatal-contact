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
	# this tick predicts on top of them (GSNetConfig.reconcile_once_per_frame; by name for
	# an older shell's gs-net, where each snapshot already reconciled as it came).
	if net.has_method(&"flush_reconcile"):
		var replays := probe_replays_before()
		net.call(&"flush_reconcile")
		probe_replays_after(replays)
		FcFrameProbe.add(&"reconcile", t)
		t = Time.get_ticks_usec()
	# [b]Through gs-net's predictor, not around it[/b] (`GSNetManager.predict_tick`, API 10).
	# Simulating the predicted behaviours here by hand predicted the same thing, but the
	# predictor never saw these ticks: `skip_matching_replays` had nothing remembered to
	# compare a snapshot with unless a replay had happened to cover its tick, so most snapshots
	# replayed the whole lead, and the net graph's prediction row read 0 ms/s. By name, with
	# the old loop kept, for an older shell's gs-net.
	#
	# [b]The old loop predicts what the server will compute, and says so.[/b] The web shell
	# pinned 2026-10-17 has gs-net 0.1.12: the skip (`skip_matching_replays`, `_remember`)
	# but no `predict_tick`. That loop predicted on the command as typed while the server ran
	# it as it arrived, rounded by the wire, so the prediction drifted off the server's by
	# millimetres a tick and never matched a snapshot; and it remembered nothing, so nothing
	# could be skipped anyway. Every snapshot replayed the whole lead: 29-41 ticks re-simulated
	# a frame in a browser, the frame's largest cost. Rounding the command the way the wire
	# does (what `predict_tick` does under `predict_wire_input`) and remembering each tick
	# took a replica of that shell (24 s against three bots) from 92 of 500 snapshots skipped and
	# 9.2 ticks re-simulated a frame to 458 of 485 skipped and 0.6.
	if net.has_method(&"predict_tick"):
		net.call(&"predict_tick", tick, command)
	else:
		# Same object as the one buffered above, so its replays run on the rounded one too.
		var wire := GSNetWriter.new(32)
		command.write(wire)
		command.read(GSNetReader.new(wire.to_bytes()))
		var remember := net.predictor != null and net.predictor.has_method(&"_remember")
		for identity in net.registry.predicted():
			for behaviour in identity.behaviours:
				if behaviour.has_method("_net_apply_input"):
					behaviour.call("_net_apply_input", command, tick)
				behaviour._net_simulate(tick, net.clock.tick_duration())
			if remember:
				net.predictor.call(&"_remember", identity, tick)
	FcFrameProbe.add(&"predict", t)
	# After the predict, which rounds the command as the wire does: the copies sent again are the rounded ones.
	var batch := _native_batch()
	if batch != null and not (_batch_rows and batch.call(&"push_command", command.native_row(), command.native_targets())):  # perf-lint: allow dynamic_call one call a tick, an optional library's class
		var body := GSNetWriter.new(32)
		command._write(body)
		batch.call(&"push", tick, command.delta, fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK), body.to_bytes(), body.bit_length())  # perf-lint: allow dynamic_call one call a tick, an optional library's class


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
	var native := _native_batch()
	if native != null:
		return _encode_native(native, command)

	# The ones before this tick from the replay history; this one from the arguments,
	# because a caller may encode before or after `client_tick` recorded it.
	var batch: Array = Array(net.local_inputs().recent(INPUT_COPIES, tick - 1))
	batch = batch.slice(maxi(0, batch.size() - (INPUT_COPIES - 1)))
	_note_own_tap(command, batch)
	batch = _with_pending_taps(batch, tick)
	batch.append(command)

	var writer := GSNetWriter.new()
	GSNetInput.write_batch(writer, batch)

	var out := net.encode_ack()
	out.append_array(writer.to_bytes())
	return out


## gs-sim's [code]GSSimInputBatch[/code], which keeps the commands and taps and packs the packet; null for the script
## below: `cl_native_input 0`, or a gs-sim without it.
var _input_batch: RefCounted = null
var _input_batch_asked := false
## Whether the library writes a command's fields too (`push_command`), not only packs written ones.
var _batch_rows := false


func _native_batch() -> RefCounted:
	if not _input_batch_asked:
		_input_batch_asked = true
		if ClassDB.class_exists(&"GSSimInputBatch") and FcFrameProbe.launch_value("cl_native_input") != "0":
			_input_batch = ClassDB.instantiate(&"GSSimInputBatch") as RefCounted
			_batch_rows = _input_batch != null and _input_batch.has_method(&"encode_command")
	return _input_batch


## [method encode_input] in one call: only this command's own fields are written here.
func _encode_native(batch: RefCounted, command: FcNetCommand) -> PackedByteArray:
	var oldest := net.local_inputs().oldest()
	var limits := PackedInt64Array([INPUT_COPIES, RESENT_TAPS_MAX, late_fire_max_ticks()])
	if _batch_rows:
		var packed: PackedByteArray = batch.call(&"encode_command", net.encode_ack(), command.native_row(), command.native_targets(),  # perf-lint: allow dynamic_call one call a tick, an optional library's class
				oldest.tick if oldest != null else command.tick, limits)
		if not packed.is_empty():
			return packed
	var body := GSNetWriter.new(32)
	command._write(body)
	var packed: PackedByteArray = batch.call(&"encode", command.tick, command.delta, command.fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK),  # perf-lint: allow dynamic_call one call a tick, an optional library's class
			body.to_bytes(), body.bit_length(), oldest.tick if oldest != null else command.tick, limits)
	var out := net.encode_ack()
	out.append_array(packed)
	return out


## The client's own taps (the command the trigger went down on), oldest first, sent again in front of every packet's
## copies until the server could no longer fire them ([method late_fire_max_ticks] old). Five copies of a tick are
## five packets; when all five are lost, or a stall sends the next packet after they are out of the window, the tap
## the client drew never reached the server. The server keeps the first copy of each tick it sees
## ([method _note_late_fires] and the input buffer both skip a tick already seen), so a resend fires nothing twice.
var _pending_taps: Array[FcNetCommand] = []
## The most [member _pending_taps] one packet carries: the batch's four-bit count less the copies.
const RESENT_TAPS_MAX := 15 - INPUT_COPIES


func _note_own_tap(command: FcNetCommand, before: Array) -> void:
	if not command.fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK):
		return
	if not _pending_taps.is_empty() and _pending_taps[-1].tick >= command.tick:
		return
	var prior: FcNetCommand = null
	if not before.is_empty():
		prior = before[-1] as FcNetCommand
	if prior != null and prior.tick == command.tick - 1 and prior.fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK):
		return
	# Its own copy: the client's fire command is one object it rewrites every tick, so a tap sent again
	# carried that tick's buttons, the trigger already up.
	command.fire = command.fire.duplicate_command()
	_pending_taps.append(command)


## [param batch] (the copies before [param tick], oldest first) with the pending taps older than its first copy in front.
func _with_pending_taps(batch: Array, tick: int) -> Array:
	var window := late_fire_max_ticks()
	while not _pending_taps.is_empty() and tick - _pending_taps[0].tick >= window:
		_pending_taps.pop_front()
	if _pending_taps.is_empty():
		return batch
	var first: int = (batch[0] as GSNetInput).tick if not batch.is_empty() else tick
	var front: Array = []
	for tap in _pending_taps:
		if tap.tick < first:
			front.append(tap)
	if front.is_empty():
		return batch
	front = front.slice(maxi(0, front.size() - RESENT_TAPS_MAX))
	front.append_array(batch)
	return front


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
	if _library_feet:
		var named: Variant = _shot_targets.ask(net, _behaviours, eye, aim, PackedFloat64Array([tick, cone if eye != Vector3.INF else -2.0, render, newest, fresh, room.x, room.y,
				SHOT_BRACKET_SLACK, net.config.max_extrapolation_sec * float(net.config.tick_rate), FcNetCommand.EASE_PER_M]))
		if named is Array:
			return named
	for id: int in _behaviours:
		var other: FcPlayerNet = _behaviours[id]
		if other.identity == null or other.identity.predicted or other.player == null or not other.player.is_alive():
			continue
		var to := other.player.global_position + Vector3.UP - eye
		if eye != Vector3.INF and cone > -1.5 and to.length_squared() > 0.01 and aim.dot(to.normalized()) < cone:
			continue
		var samples: Array = net.interpolator.track_samples(other.identity.net_id)
		var own := _own_pair(samples, render, newest)
		var drawn: Variant = _drawn_feet_of(other) if fresh and own.x >= 0 else null
		var ease := _drawn_ease(drawn, samples, own, render) if drawn is Vector3 else Vector3i.ZERO
		if own.x >= 0 and (own != room or render >= float(own.y) or ease != Vector3i.ZERO):
			var entry := [other.identity.net_id, tick - own.x, own.y - own.x]
			if ease != Vector3i.ZERO:
				entry.append_array([ease.x, ease.y, ease.z])
			out.append(entry)
	return out

## Where the frame on screen drew [param other]'s feet: from the interpolator when it keeps its draws, else what [method draw_frame] noted. An entity that frame
## did not draw stands where its state says.
func _drawn_feet_of(other: FcPlayerNet) -> Variant:
	if not _library_feet:
		return _drawn_feet.get(other.identity.net_id)
	var drawn: Variant = net.interpolator.call(&"drawn_at", other.identity.net_id, &"net_position")  # perf-lint: allow dynamic_call per target of a shot, by name for an older gs-net
	return drawn if drawn is Vector3 else other.net_position


## How far, in millimetres, [param drawn] sits off the line through [param pair]'s samples at [param render], the shot's view tick: the resume ease (GSNetInterpolator._ease_resume) the server cannot see.
## Measured where the server's [method _target_source] puts the line for that view tick (clamped inside the pair, run on past the newer, held past `max_extrapolation_sec`),
## not at the drawn frame's own tick: the server adds the ease to its line at the view tick, so a fast target's line moving between the two ticks would land the shot off the drawn body.
func _drawn_ease(drawn: Vector3, samples: Array, pair: Vector2i, render: float) -> Vector3i:
	var a: Variant = null
	var b: Variant = null
	for sample: Dictionary in samples:
		if int(sample["tick"]) == pair.x:
			a = (sample["values"] as Dictionary).get(&"net_position")
		elif int(sample["tick"]) == pair.y:
			b = (sample["values"] as Dictionary).get(&"net_position")
	if not (a is Vector3 and b is Vector3):
		return Vector3i.ZERO
	var at := render
	if render <= float(pair.y) + SHOT_BRACKET_SLACK:
		at = clampf(render, float(pair.x), float(pair.y))
	elif render - float(pair.y) > net.config.max_extrapolation_sec * float(net.config.tick_rate):
		at = float(pair.y)
	var t := (at - float(pair.x)) / float(pair.y - pair.x)
	var off := (drawn - (a as Vector3).lerp(b as Vector3, t)) * FcNetCommand.EASE_PER_M
	return Vector3i(roundi(off.x), roundi(off.y), roundi(off.z))

## The [member FcNetCommand.weapon] of a firing command at [param tick]: the predicted player's weapon in hand, 0 while a switch is pending (bar a deploy ending at [param tick]; the server's own switch decides then) or with none.
## Read before this tick predicts, like the rest of the command: the weapon the prediction fires with unless the command's own slot starts a switch, which holds it.
func _local_weapon(tick: int) -> int:
	for id: int in _behaviours:
		var mine: FcPlayerNet = _behaviours[id]
		if mine.identity != null and mine.identity.predicted and mine.player != null:
			var arsenal: GSWeaponArsenal = mine.player.arsenal
			if arsenal == null:
				return 0
			# A deploy ending on this very tick finishes before the weapon tick fires: that shot is the new weapon's, not "mid-switch".
			if arsenal.is_switching() and not (arsenal.has_method(&"in_hand_by") and arsenal.call(&"in_hand_by", tick)):
				return 0
			var def := arsenal.current_def()
			return FcContent.weapon_index(def.id) if def != null else 0
	return 0


## Where this client's own player's eye is, or [constant Vector3.INF] for none.
func _local_eye() -> Vector3:
	for id: int in _behaviours:
		var mine: FcPlayerNet = _behaviours[id]
		if mine.identity != null and mine.identity.predicted and mine.player != null:
			return mine.player.global_position + Vector3(0.0, FcPlayer.eye_height(), 0.0)
	return Vector3.INF

## The two samples of [param samples] (`{tick, ...}`, oldest first) the interpolator draws between at [param render] (GSNetInterpolator.sample), counting none past tick [param newest]:
## the newest two when it is past the newest, (-1, -1) when it holds one.
static func _own_pair(samples: Array, render: float, newest: int) -> Vector2i:
	var n := samples.size()
	while n > 0 and int(samples[n - 1]["tick"]) > newest:
		n -= 1
	if n < 2 or render <= float(samples[0]["tick"]):
		return Vector2i(-1, -1)
	if render >= float(samples[n - 1]["tick"]):
		return Vector2i(int(samples[n - 2]["tick"]), int(samples[n - 1]["tick"]))
	for i in range(n - 2, -1, -1):
		if render > float(samples[i]["tick"]):
			return Vector2i(int(samples[i]["tick"]), int(samples[i + 1]["tick"]))
	return Vector2i(-1, -1)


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
## Where that frame drew each remote player, by net id: a snapshot read since moves `net_position` on, not the body on screen.
var _drawn_feet: Dictionary = {}
## Whether the interpolator answers for the frame's feet itself (gs-net API 36 and gs-sim, `cl_interp_lean`): then [member _drawn_feet] stays empty.
var _library_feet := false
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
		# Written over in place: the same keys frame after frame, no rehash. A key left by a player gone or now
		# predicted is never read (the lag pass looks up only remote players this loop writes), and the set is
		# trimmed when it outgrows the players.
		if _drawn_feet.size() > _behaviours.size():
			_drawn_feet.clear()
		if _feet_asked != net.interpolator:
			_feet_asked = net.interpolator
			_library_feet = _feet_asked.has_method(&"keeps_draws") and bool(_feet_asked.call(&"keeps_draws"))  # perf-lint: allow dynamic_call once per interpolator
			if not net.is_server and game != null:
				if game.hull_near == null:
					game.hull_near = FcHullNear.new(_hull_view)
				game.hull_near.bind(_feet_asked if _library_feet else null, _behaviours)
		if not _library_feet and not (FcPlayer.feet_native and _write_feet_native()):
			for id: int in _behaviours:
				var other: FcPlayerNet = _behaviours[id]
				if other.identity != null and not other.identity.predicted:
					_drawn_feet[other.identity.net_id] = other.net_position
		if lap != 0: lap = FcFrameProbe.lap(&"i_feet", lap)


var _feet_lod: Object = null


## The `_drawn_feet` write in gs-sim (`GSSimPresentLod.write_feet`, `cl_drawn_feet_native`): the same keys and feet as the
## script loop above. False when the library has no such call, so the caller loops in script.
func _write_feet_native() -> bool:
	if _feet_lod == null:
		if not ClassDB.class_exists(&"GSSimPresentLod") or not ClassDB.class_has_method(&"GSSimPresentLod", &"write_feet"):
			return false
		_feet_lod = ClassDB.instantiate(&"GSSimPresentLod")
	_feet_lod.write_feet(_behaviours, _drawn_feet)  # perf-lint: allow dynamic_call once per frame
	return true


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


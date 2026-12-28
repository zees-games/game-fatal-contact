extends "fc_net_bridge_link.gd"

const FcNetCommand := preload("fc_net_command.gd")
const FcWeaponCommand := preload("fc_weapon_command.gd")

## The server side of a late or dropped fire command: what the input buffer skipped is queued here and fired on
## a later command with the view the shooter drew. [FcNetBridge] calls these from `receive_input`.


## Shots whose command reached the server after its tick was simulated, per peer, oldest first:
## each [tick, view tick or -1, view_back, view_span, yaw, pitch, view target pairs, weapon, aim held]. See [method _note_late_fires].
var late_fires: Dictionary = {}
## Release edges whose command came after its tick, per peer, oldest first, in the same shape ([method _note_late_release]).
var late_releases: Dictionary = {}
## Late shots fired on the tick after they arrived, and late shots too old to fire.
var late_fire_honoured := 0
var late_fire_dropped := 0
## Taps the input buffer dropped past its capacity and queued to fire on their own tick ([method _note_overflow_fires]).
var overflow_fires_queued := 0
## The ticks each peer's commands have reached the server on, any copy: a resend of one is not a late shot.
var _seen_ticks: Dictionary = {}

## The least number of ticks after its own a late shot is still fired (a quarter second at 64 Hz); see [method late_fire_max_ticks].
const LATE_FIRE_MAX_TICKS := 16


## How many ticks after its own a late shot is still fired: the shot rewind's window (`fc_max_unlag_ms`, at most [constant
## FcGame.COLLISION_LAG_MAX_SEC], 32 ticks at 66 Hz), never under [constant LATE_FIRE_MAX_TICKS].
func late_fire_max_ticks() -> int:
	if game == null or game.max_unlag_ms <= 0.0:
		return LATE_FIRE_MAX_TICKS
	return maxi(LATE_FIRE_MAX_TICKS, ceili(minf(game.max_unlag_ms * 0.001, FcGame.COLLISION_LAG_MAX_SEC) * float(game.tick_rate)))


## Counts a late shot fired or dropped, on the bridge and in the game's rewind counts (`late_fired`, `late_dropped`), so a dropped
## one is in the `sv_shot_rewind_log_sec` line and never silent.
func _count_late_fire(honoured: bool) -> void:
	if honoured:
		late_fire_honoured += 1
	else:
		late_fire_dropped += 1
	if game != null:
		game.count_shot_rewind(&"late_fired" if honoured else &"late_dropped")


## Finds the shots in [param batch] whose command is new here but for a tick the server has simulated. Three lost packets and a late fourth left the
## only copy of a tap behind its tick, and [method GSNetInput.Buffer.push_batch] skips such a copy without a count: the shooter saw the shot and the
## server never fired it.
func _note_late_fires(peer_id: int, buffer: GSNetInput.Buffer, batch: Array) -> void:
	var seen: Dictionary = _seen_ticks.get_or_add(peer_id, {})
	var consumed := buffer.last_consumed_tick()
	# Whether each tick in the packet holds the trigger, so a late tick is judged against the one before it.
	var held_here: Dictionary = {}
	for item in batch:
		var each := item as FcNetCommand
		if each != null:
			held_here[each.tick] = each.fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK)
	for i in batch.size():
		var command := batch[i] as FcNetCommand
		if command == null or seen.has(command.tick):
			continue
		var held := command.fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK)
		seen[command.tick] = held
		if consumed >= 0 and command.tick <= consumed and not held \
				and bool(held_here.get(command.tick - 1, seen.get(command.tick - 1, false))):
			_note_late_release(peer_id, command)
		if consumed < 0 or command.tick > consumed or not held:
			continue
		# Only the tick the trigger went down on is the tap. A tap held for three ticks that all came late queued three
		# shots, the second and third fired one after another on the commands after it, and their cooldown refused the
		# shooter's next tap: the client drew one shot per tap and the server fired some taps twice and the next never.
		if bool(held_here.get(command.tick - 1, seen.get(command.tick - 1, false))):
			continue
		# Its next tick reached the server earlier, still held, and was simulated: that tick took the tap's edge and fired it.
		if command.tick + 1 <= consumed and bool(seen.get(command.tick + 1, false)):
			continue
		var age := consumed - command.tick
		if age >= late_fire_max_ticks():
			_count_late_fire(false)
			if i != batch.size() - 1:
				# The packet's own command is counted late by the buffer.
				buffer.late_count += 1
			continue
		var view := float(command.tick) - command.view_lag_ticks() if command.view_lag_q >= 0 else -1.0
		var aim: Vector2 = FcWeaponCommand.shot.aim(command.move, command.fire)
		(late_fires.get_or_add(peer_id, []) as Array).append([command.tick, view, command.view_back, command.view_span, aim.x, aim.y, command.view_target_pairs(), command.weapon, command.fire.is_pressed(GSWeaponCommand.BUTTON_AIM)])
	if seen.size() > 256:
		for tick: int in seen.keys():
			if tick < consumed - 128:
				seen.erase(tick)


## Keeps a release edge whose command reached the server after its tick, for [method take_late_release]: gs-net repeated the held trigger over the
## ticks it starved, so a weapon that fires on release (the charge rifle) fired on the first on-time command after it, ticks later, and its HIT named
## that tick, not the one the shooter's client fired on (#13788 tap 19: client 8367, server 8370).
func _note_late_release(peer_id: int, command: FcNetCommand) -> void:
	var queue: Array = late_releases.get_or_add(peer_id, [])
	var view := float(command.tick) - command.view_lag_ticks() if command.view_lag_q >= 0 else -1.0
	var aim: Vector2 = FcWeaponCommand.shot.aim(command.move, command.fire)
	queue.append([command.tick, view, command.view_back, command.view_span, aim.x, aim.y, command.view_target_pairs(), command.weapon, command.fire.is_pressed(GSWeaponCommand.BUTTON_AIM)])
	if queue.size() > 4:
		queue.pop_front()


## The late release of [param peer_id] that [param command] (applied on [param tick], trigger up, after a held one) ends, in [method take_late_fire]'s
## shape: [fire, lag, back, span, yaw, pitch, targets, the release's own tick, its weapon]; empty for none. The shot this command fires on release is
## then the one the shooter's client fired on that tick, aimed and rewound as drawn there.
func take_late_release(peer_id: int, tick: int, command: FcNetCommand) -> Array:
	var queue: Array = late_releases.get(peer_id, [])
	if queue.is_empty() or command.fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK):
		return []
	var window := late_fire_max_ticks()
	var found: Array = []
	while not queue.is_empty() and int((queue[0] as Array)[0]) < command.tick:
		var entry: Array = queue.pop_front()
		if tick - int(entry[0]) < window:
			found = entry
	if found.is_empty():
		return []
	# The shooter pressed again between that release and this command: this release is another one, on time.
	var seen: Dictionary = _seen_ticks.get(peer_id, {})
	for t in range(int(found[0]) + 1, command.tick):
		if bool(seen.get(t, false)):
			return []
	var behind := tick - int(found[0])
	var view: float = found[1]
	var back: int = int(found[2])
	return [command.fire, float(tick) - view if view >= 0.0 else command.view_lag_ticks(),
		back + behind if back >= 0 else command.view_back, int(found[3]) if back >= 0 else command.view_span,
		float(found[4]), float(found[5]), found[6], int(found[0]), int(found[7])]


## Queues the taps among the commands [method GSNetInput.Buffer.push_batch] just dropped unconsumed past its capacity (those older than the buffer's
## oldest now, from [param before] the push and [param batch]), as late shots for their own tick: the server reaches that tick on a starved,
## neutralised command and [method take_late_fire] fires the tap there, aimed as the shooter drew it.
func _note_overflow_fires(peer_id: int, buffer: GSNetInput.Buffer, before: Array, batch: Array) -> void:
	var consumed := buffer.last_consumed_tick()
	var oldest := buffer.oldest()
	var kept_from: int = oldest.tick if oldest != null else 0x7fffffff
	var seen: Dictionary = _seen_ticks.get_or_add(peer_id, {})
	var dropped: Dictionary = {}
	for item in before + batch:
		var command := item as FcNetCommand
		if command != null and command.tick > consumed and command.tick < kept_from:
			dropped[command.tick] = command
	if dropped.is_empty():
		return
	var queue: Array = late_fires.get_or_add(peer_id, [])
	var ticks: Array = dropped.keys()
	ticks.sort()
	for tick: int in ticks:
		var command := dropped[tick] as FcNetCommand
		if not command.fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK):
			continue
		# Held across: the tick before took the edge, or the kept tick after takes it on time. A tick after that was
		# dropped too takes nothing: a tap held three ticks that all overflowed was skipped as "the next takes it" on
		# every one of them, and the server never fired it (taps_queued 183, server nothing, on a server at 7% speed).
		if bool(seen.get(tick - 1, false)) or (tick + 1 >= kept_from and bool(seen.get(tick + 1, false))):
			continue
		var already := false
		for entry: Array in queue:
			if int(entry[0]) == tick:
				already = true
				break
		if already:
			continue
		var view := float(tick) - command.view_lag_ticks() if command.view_lag_q >= 0 else -1.0
		var aim: Vector2 = FcWeaponCommand.shot.aim(command.move, command.fire)
		queue.append([tick, view, command.view_back, command.view_span, aim.x, aim.y, command.view_target_pairs(), command.weapon, command.fire.is_pressed(GSWeaponCommand.BUTTON_AIM)])
		overflow_fires_queued += 1
	queue.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))


## Puts the oldest late shot of [param peer_id] on [param command] (for [param tick]) when that command is not firing itself, with the view lag the shooter drew it at moved to this tick. Returns
## [fire, lag, back, span, yaw, pitch, targets, the shot's own tick, its weapon] for the player to use, or an empty array. A late shot that waits too long behind firing commands is dropped and counted.
func take_late_fire(peer_id: int, tick: int, command: FcNetCommand) -> Array:
	var queue: Array = late_fires.get(peer_id, [])
	if queue.is_empty():
		return []
	var window := late_fire_max_ticks()
	while not queue.is_empty() and tick - int((queue[0] as Array)[0]) >= window:
		queue.pop_front()
		_count_late_fire(false)
	if queue.is_empty():
		return []
	var due := int((queue[0] as Array)[0])
	if due > tick:
		# A tap the input buffer dropped ahead of the server ([method _note_overflow_fires]) waits for its own tick.
		return []
	if due == tick and command.tick == tick and command.fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK):
		# A resend of the dropped command came back in time and fires the tap on time itself.
		queue.pop_front()
		return []
	if command.fire.is_pressed(GSWeaponCommand.BUTTON_ATTACK) and not _held_since(peer_id, int((queue[0] as Array)[0]), command.tick):
		# A new tap of its own on this command: it fires now, and the late one waits for a command that does not.
		return []
	# Not firing, or the late tap still held (its first ticks came late, this one on time): the late tap fires here, once,
	# aimed and rewound as the shooter drew it, rather than the held tick firing it as if it had been pressed now.
	var late: Array = queue.pop_front()
	_count_late_fire(true)
	var fire := command.fire.duplicate_command()
	fire.set_button(GSWeaponCommand.BUTTON_ATTACK, true)
	# Down the sights as the tap was, not as the command it rides on: a scoped shot fired on a starved or later command
	# otherwise took the hip cone on the server while the shooter predicted it without spread.
	if late.size() > 8:
		fire.set_button(GSWeaponCommand.BUTTON_AIM, bool(late[8]))
	var behind := tick - int(late[0])
	var view: float = late[1]
	var back: int = int(late[2])
	return [fire, float(tick) - view if view >= 0.0 else command.view_lag_ticks(),
		back + behind if back >= 0 else command.view_back, int(late[3]) if back >= 0 else command.view_span, float(late[4]), float(late[5]), late[6], int(late[0]), int(late[7])]


## Whether [param peer_id] held the trigger on every tick from [param from_tick] up to (not including) [param to_tick], as far as
## the commands that reached the server tell: the on-time command at [param to_tick] is then the same tap as the late one.
func _held_since(peer_id: int, from_tick: int, to_tick: int) -> bool:
	var seen: Dictionary = _seen_ticks.get(peer_id, {})
	for t in range(from_tick, to_tick):
		if not bool(seen.get(t, false)):
			return false
	return true


## `[at, older, span]`, the view [method remote_feet] reads every other player at for [param mover_id] on [param tick];
## empty on a client, with the trace on, or with no lag to read at. Fills [member FcGame.remote_wire].
func remote_view(mover_id: int, tick: int) -> PackedFloat64Array:
	var mover: FcPlayerNet = _behaviours.get(mover_id)
	if solid_trace or mover == null or game == null or net == null or not net.is_server or net.config == null:
		return PackedFloat64Array()
	var lag := game.collision_lag(mover.last_view_lag)
	if lag < 0.0:
		return PackedFloat64Array()
	game.remote_wire[0] = net.config.world_extent
	game.remote_wire[1] = net.config.position_bits()
	return PackedFloat64Array([float(tick) - lag, _view_older(mover, tick, lag), mover.last_view_span])  # perf-lint: allow alloc one small array per lagged mover per tick

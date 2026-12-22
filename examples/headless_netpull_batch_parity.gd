extends Node

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcPlayerNet := preload("../game/fc_player_net.gd")
const FcNetPullNative := preload("../game/fc_net_pull_native.gd")
const FcNetPullWeapons := preload("../game/fc_net_pull_weapons.gd")
const FcNetPullBatch := preload("../game/fc_net_pull_batch.gd")
const MoveParity := preload("headless_netpull_native_parity.gd")
const WeaponParity := preload("headless_netpull_weapons_parity.gd")

## The batched pull (FcNetPullBatch, `sv_net_pull_batch`, with and without `sv_net_pull_apply_native`, `sv_net_pull_resident` and `sv_net_pull_rest_native`) writes every replicated net_* field,
## the identity's relevance and aim and the snapshot state bytes as each player's own FcPlayerNet.pull does, to the bit, over seeded bots and
## people, arsenals, rigs and wind-ups. Without the library the suite says so.

const ROUNDS := 4000
const SEED := 6262
const PLAYERS := 6
## [max_speed, velocity_bits, yaw_bits, pitch_bits]: MoveParity.WIRES, then a velocity width only the script handles.
const WIRES := [[0.0, 0, 0, 0], [100.0, 12, 0, 0], [40.0, 10, 9, 8], [300.0, 16, 12, 16], [10.0, 1, 1, 1], [100.0, 63, 16, 16]]
const DECLINED := 5
const CONTINUED := 2000

var _checks := 0
var _failed := 0
var _move := MoveParity.new()
var _weapon := WeaponParity.new()
var _fields: Array[StringName] = []
var _base: Array = []


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _check(condition: bool, what: String, detail := "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _run() -> void:
	print("FC — every player's pull in one call: batch and per-player pulls agree")
	var game := FcGame.new()
	game.name = "G"
	game.tick_rate = 64
	game.headless = true
	game.register_service = false
	game.mode = FcMode.team_deathmatch()
	add_child(game)
	_check(game.setup(FcMap.dm_atrium()).ok, "a game sets up")
	game.start(0)
	for k in PLAYERS:
		var _added := game.add_player(31 + k, "P%d" % k)
	game.tick({})
	var nets: Array = []
	var configs: Array = []
	_make_nets(game, nets, configs)

	var native := FcNetPullBatch.native() != null and FcNetPullNative.native_pack() != null and FcNetPullWeapons.native() != null
	if not native:
		print("gs-sim has no GSSimFpsNetPullBatch: only the per-player lanes are exercised")
	var was := [FcPlayerNet.hold_subquantum, FcNetPullBatch.enabled, FcNetPullNative.enabled, FcNetPullWeapons.weapons_enabled,
			FcNetPullWeapons.content_enabled, FcNetPullBatch.apply_native, FcNetPullBatch.resident, FcNetPullBatch.rest_native]
	if native:
		_check(FcNetPullBatch.applies_natively(), "gs-sim writes the batch's fields (GSSimFpsNetPullBatch.pull_apply)")
		_check(FcNetPullBatch.resides(), "gs-sim keeps the players' rows (GSSimFpsNetPullBatch.pull_resident)")
		_check(FcNetPullBatch.rests(), "gs-sim writes the vitals, flags and aim (GSSimFpsNetPullBatch.write_rest)")
	_compare(nets, configs, native, was)
	for net: FcPlayerNet in nets:
		net.identity.free()
		net.free()
	_move.free()
	_weapon.free()
	var expected := 12 if native else 7
	var ok := _failed == 0 and _checks == expected
	print("%d checks, %d failed (expected %d)" % [_checks, _failed, expected])
	get_tree().quit(0 if ok else 1)


## Fills [param nets] and [param configs] with one bound net per player of [param game], and the list of net_* fields.
func _make_nets(game: FcGame, nets: Array, configs: Array) -> void:
	for k in PLAYERS:
		var net := FcPlayerNet.new()
		net.player = game.player_for(31 + k)
		net._bind(GSNetConfig.new())
		var identity := GSNetIdentity.new()
		identity.is_authoritative = true
		identity.owner_peer_id = 0 if k % 2 == 0 else 7 + k
		net.identity = identity
		nets.append(net)
		configs.append(GSNetConfig.new())
	for p in nets[0].get_property_list():
		if (p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE) and String(p.name).begins_with("net_"):
			_fields.append(StringName(p.name))
	for f in _fields:
		_base.append(nets[0].get(f))
	var armed := true
	for net: FcPlayerNet in nets:
		armed = armed and net.player.weapons != null and net.player.weapons.arsenal != null and not net.player.arsenal._slots.is_empty()
	_check(armed and _fields.size() > 30, "every player has a rig and an armed arsenal", "%d net_* fields" % _fields.size())


## Runs the rounds and the kept ticks, puts the switches back to [param was] and checks what they found.
func _compare(nets: Array, configs: Array, native: bool, was: Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var run := _rounds(nets, configs, rng, native)
	var differ: Array = run[0]
	var first: String = run[1]
	var batched: int = run[2]
	var expect_batched: int = run[3]
	var went_on := _continue(nets, configs, rng)
	FcPlayerNet.hold_subquantum = was[0]
	FcNetPullBatch.enabled = was[1]
	FcNetPullNative.enabled = was[2]
	FcNetPullWeapons.weapons_enabled = was[3]
	FcNetPullWeapons.content_enabled = was[4]
	FcNetPullBatch.apply_native = was[5]
	FcNetPullBatch.resident = was[6]
	FcNetPullBatch.rest_native = was[7]
	print("  %d rounds of %d players, %d player pulls through the batch" % [ROUNDS, PLAYERS, batched])
	_check(differ[0] == 0, "batch net_* equal each player's script pull to the bit", "%d differ; %s" % [differ[0], first])
	_check(differ[1] == 0, "and each player's native pull", "%d differ; %s" % [differ[1], first])
	_check(differ[2] == 0, "and the batch with the script writing the fields, snapshot bytes included", "%d differ; %s" % [differ[2], first])
	_check(differ[3] == 0, "and the batch over rows gs-sim keeps", "%d differ; %s" % [differ[3], first])
	_check(went_on[0] == 0 and went_on[1] > 0, "kept rows still equal the script tick after tick, writing only what changed",
			"%d of %d ticks differ, %d held a value; %s" % [went_on[0], CONTINUED, went_on[1], went_on[2]])
	if native:
		_check(batched == expect_batched, "every player the batch can pull went through it, the declined width did not",
				"%d of %d" % [batched, expect_batched])
		FcNetPullBatch.enabled = false
		_check(FcNetPullBatch.pull_all(nets, ROUNDS + 1) == 0, "sv_net_pull_batch 0 pulls nobody")
		FcNetPullBatch.enabled = was[1]
		_bench(nets, configs, rng)


## [constant ROUNDS] seeded rounds in five lanes (batch with gs-sim writing the fields, script, per-player natives, batch
## with the script writing them, batch over kept rows): [differences per other lane, the first, players batched, players the batch should take].
func _rounds(nets: Array, configs: Array, rng: RandomNumberGenerator, native: bool) -> Array:
	var differ := [0, 0, 0, 0]
	var first := ""
	var batched := 0
	var expect_batched := 0
	for i in ROUNDS:
		FcPlayerNet.hold_subquantum = i % 11 != 0
		var start := rng.state
		var lanes: Array = []
		for lane in 5:
			rng.state = start
			_seed_round(nets, configs, rng, i, i % 2 == 0)
			_set_natives(lane != 1, lane != 1 and lane != 2)
			FcNetPullBatch.apply_native = lane != 3
			FcNetPullBatch.resident = lane == 4
			if lane != 1 and lane != 2:
				var n := FcNetPullBatch.pull_all(nets, i)
				if lane == 0:
					batched += n
				for net: FcPlayerNet in nets:
					if net._batched_tick != i:
						net.pull()
			else:
				for net: FcPlayerNet in nets:
					net.pull()
			lanes.append(_read(nets))
		if native:
			for k in PLAYERS:
				if FcPlayerNet.hold_subquantum and (i + k) % WIRES.size() == DECLINED:
					continue
				expect_batched += 1
		for other in 4:
			if var_to_bytes(lanes[0]) != var_to_bytes(lanes[other + 1]):
				differ[other] += 1
				if first == "":
					first = "round %d vs %s: %s" % [i, ["script", "native", "script apply", "resident"][other],
						_first_diff(lanes[0], lanes[other + 1])]
	return [differ, first, batched, expect_batched]


## Seeds every player's movement, held values, wire widths, rig and wind-up from [param rng], then poisons each
## net_* field (alternating bools by [param poison]) and puts back the held movement values.
func _seed_round(nets: Array, configs: Array, rng: RandomNumberGenerator, at: int, poison: bool) -> void:
	for k in nets.size():
		var net: FcPlayerNet = nets[k]
		var wire: Array = WIRES[(at + k) % WIRES.size()]
		_move._configure(net, configs[k], wire)
		var state: GSFpsState = net.player.controller.state
		_move._randomize(state, rng)
		var held := _move._held(state, rng, wire)
		var arsenal: GSWeaponArsenal = net.player.arsenal
		net.player.windup = _weapon._randomize(net.player.weapons, arsenal, arsenal._slots.keys(), rng)
		for f in _fields.size():
			var v: Variant = _base[f]
			match typeof(v):
				TYPE_BOOL:
					v = poison
				TYPE_INT:
					v = -7
				TYPE_FLOAT:
					v = -7.0
			net.set(_fields[f], v)
		for f in MoveParity.FIELDS.size():
			net.set(MoveParity.FIELDS[f], held[f])
		net._batched_tick = -1
		net._pull_row = null
		net.identity.always_relevant = not poison
		net.identity.interest_aim = Vector3(7.0, 7.0, 7.0)
		_vary_rest(net.player, rng)


## Moves the player values the rest of the pull reads: the look, the vitals, the flags, the challenge and the points.
func _vary_rest(player: Object, rng: RandomNumberGenerator) -> void:
	player._command.yaw = rng.randf_range(-720.0, 720.0)
	player._command.pitch = rng.randf_range(-89.0, 89.0)
	player.health.health = rng.randf_range(-5.0, 2500.0)
	player.health.armour = rng.randf_range(0.0, 120.0)
	player.health.alive = rng.randi() % 4 != 0
	player.challenge = rng.randi_range(-3, 140)
	player.challenge_value = rng.randi_range(-10, 70000)
	player.app_points = rng.randi_range(-10, 70000)
	for flag: StringName in [&"blinded", &"app_points_on", &"beacon", &"flashlight", &"protected_view", &"invulnerable_view"]:
		player.set(flag, rng.randi() % 2 == 0)


## [constant CONTINUED] ticks with nothing poisoned between them, so the kept rows' own last values decide what is written:
## [param nets] through the resident batch, a second net per player through the script. Most ticks only nudge the movement
## (the sub-quantum hold) and leave the weapon. [ticks that differ, ticks a hold kept a velocity, the first difference].
func _continue(nets: Array, configs: Array, rng: RandomNumberGenerator) -> Array:
	var twins: Array = []
	var twin_configs: Array = []
	_seed_round(nets, configs, rng, 0, false)
	_make_twins(nets, twins, twin_configs)
	var differ := 0
	var held := 0
	var first := ""
	FcNetPullBatch.apply_native = true
	FcNetPullBatch.resident = true
	for i in CONTINUED:
		# A spell of the script writing the rest, over rows gs-sim keeps.
		FcNetPullBatch.rest_native = i % 150 < 130
		FcPlayerNet.hold_subquantum = (i / 40) % 5 != 0
		for k in nets.size():
			var net: FcPlayerNet = nets[k]
			var wire: Array = WIRES[(i / 60 + k) % WIRES.size()]
			_move._configure(net, configs[k], wire)
			_move._configure(twins[k], twin_configs[k], wire)
			var state: GSFpsState = net.player.controller.state
			if i % 8 == 0:
				_move._randomize(state, rng)
			else:
				state.velocity += Vector3(rng.randf_range(-0.001, 0.001), 0.0, 0.0)
			var arsenal: GSWeaponArsenal = net.player.arsenal
			match rng.randi() % 6:
				0:
					net.player.windup = _weapon._randomize(net.player.weapons, arsenal, arsenal._slots.keys(), rng)
				1:
					net.player.weapons.fire_seq += 1
				2:
					var slot := arsenal.current()
					if slot != null and slot.def.ammo_type != &"":
						arsenal.ammo().set_count(slot.def.ammo_type, rng.randi_range(0, 3000))
			match rng.randi() % 12:
				0:
					_vary_rest(net.player, rng)
				1:
					net.player.beacon = not net.player.beacon
				2:
					net.player.health.health -= 0.4
				3:
					net.player._command.yaw += 0.01
				4:
					net.identity.owner_peer_id = 0 if net.identity.owner_peer_id != 0 else 7 + k
					twins[k].identity.owner_peer_id = net.identity.owner_peer_id
			# A tick pulled alone between two batched ones drops the kept row.
			if (i + k) % 97 == 0:
				_pull_both([net], [twins[k]], -1)
		_pull_both(nets, twins, ROUNDS + 10 + i)
		if nets[0].net_velocity != nets[0].player.controller.state.velocity:
			held += 1
		var a := _read(nets)
		var b := _read(twins)
		if var_to_bytes(a) != var_to_bytes(b):
			differ += 1
			if first == "":
				first = "tick %d: %s" % [i, _first_diff(a, b)]
	for net: FcPlayerNet in twins:
		net.identity.free()
		net.free()
	return [differ, held, first]


## A second net per player of [param nets], holding the same values.
func _make_twins(nets: Array, twins: Array, twin_configs: Array) -> void:
	for net: FcPlayerNet in nets:
		var twin := FcPlayerNet.new()
		twin.player = net.player
		twin._bind(GSNetConfig.new())
		var identity := GSNetIdentity.new()
		identity.is_authoritative = true
		identity.owner_peer_id = net.identity.owner_peer_id
		twin.identity = identity
		for f in _fields:
			twin.set(f, net.get(f))
		twins.append(twin)
		twin_configs.append(GSNetConfig.new())


## Pulls [param nets] in the batch at [param tick] (-1: each alone through the natives), then [param twins] through the
## script from the same state: a pull rounds the state of a player somebody plays.
func _pull_both(nets: Array, twins: Array, tick: int) -> void:
	var before: Array[GSFpsState] = []
	for net: FcPlayerNet in nets:
		before.append(net.player.controller.state.duplicate_state())
	_set_natives(true, tick >= 0)
	if tick >= 0:
		var _n := FcNetPullBatch.pull_all(nets, tick)
	for net: FcPlayerNet in nets:
		if tick < 0 or net._batched_tick != tick:
			net.pull()
	_set_natives(false, false)
	for k in twins.size():
		twins[k].player.controller.state.copy_from(before[k])
		twins[k].pull()


## Batch on ([param batch]) needs the per-player natives on ([param natives]); both off is the script.
func _set_natives(natives: bool, batch: bool) -> void:
	FcNetPullNative.enabled = natives
	FcNetPullWeapons.weapons_enabled = natives
	FcNetPullWeapons.content_enabled = natives
	FcNetPullBatch.enabled = batch


## Every net_* field of every player, then its identity's relevance and aim and its snapshot state bytes (all declarations).
func _read(nets: Array) -> Array:
	var out: Array = []
	for net: FcPlayerNet in nets:
		for f in _fields:
			out.append(net.get(f))
		out.append(net.identity.always_relevant)
		out.append(net.identity.interest_aim)
		out.append(net._encode(net.net_vars)[0])
	return out


func _first_diff(a: Array, b: Array) -> String:
	var per := _fields.size() + 3
	for j in a.size():
		if var_to_bytes(a[j]) != var_to_bytes(b[j]):
			var f := j % per
			var what: StringName = _fields[f] if f < _fields.size() else [&"always_relevant", &"interest_aim", &"snapshot bytes"][f - _fields.size()]
			return "player %d %s: batch %s, other %s" % [j / per, what, a[j], b[j]]
	return "sizes %d, %d" % [a.size(), b.size()]


## Microseconds a tick for all players' pulls: each player alone through the natives, the batch, then over kept rows.
func _bench(nets: Array, configs: Array, rng: RandomNumberGenerator) -> void:
	_seed_round(nets, configs, rng, 0, false)
	FcPlayerNet.hold_subquantum = true
	var us := []
	for lane in 3:
		_set_natives(true, lane > 0)
		FcNetPullBatch.resident = lane == 2
		var t := Time.get_ticks_usec()
		for tick in 4000:
			if lane > 0:
				var _n := FcNetPullBatch.pull_all(nets, 100 + tick + lane * 10000)
			else:
				for net: FcPlayerNet in nets:
					net.pull()
		us.append((Time.get_ticks_usec() - t) / 4000.0)
	print("  bench, %d players: per-player %.2f us, batch %.2f us, kept rows %.2f us a tick" % [nets.size(), us[0], us[1], us[2]])

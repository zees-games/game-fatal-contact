extends "headless_net_base.gd"

## 5002df3 / 10daeef: both ends of a predicted player go on from the float32 copy of the state, a bot does not.
## EXPECTED_CHECKS is this suite's own total (the base class's CHECKS belongs to headless_net).
const EXPECTED_CHECKS := 57
const EXPECTED_SECTIONS := 4
const FcNetPullNative := preload("../game/fc_net_pull_native.gd")
const FcNetPullOwn := preload("../game/fc_net_pull_own.gd")
const FcWeaponRoles := preload("../game/fc_weapon_roles.gd")
## Pulls compared between the script and the one gs-sim call, each from its own state.
const OWN_PULLS := 200


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var errors := EngineErrors.new()
	OS.add_logger(errors)
	print("FC — float32 rounding of a pulled player")

	_build_server()
	_build_client(2, 11)
	_build_client(3, 12)
	_join_everyone()
	_run_ticks()
	var bot_session := _server_bridge.add_bot("Rounder")
	_check(bot_session != 0, "the server seats a bot")
	_test_bot_stays_unrounded(bot_session)
	_test_peer_owned_rounds_identically()
	_test_replay_stays_consistent()
	_test_own_pull_matches_script()

	OS.remove_logger(errors)
	var seen := errors.seen()
	_check(seen.is_empty(), "the engine reported no error over the whole run",
		"%d: %s" % [seen.size(), ", ".join(seen.slice(0, 3))])
	_report_sections(_entered, _completed, EXPECTED_SECTIONS, EXPECTED_CHECKS)


## A value float32 cannot hold, so rounding is observable.
func _awkward() -> Vector3:
	return Vector3(1.1 + 1e-9, 2.2 + 1e-9, 3.3 + 1e-9)


func _f32(v: float) -> float:
	return PackedFloat32Array([v])[0]


func _load_state(state: GSFpsState) -> void:
	state.position = _awkward()
	state.velocity = Vector3(4.4 + 1e-9, 0.0, -5.5 - 1e-9)
	state.stamina = 77.7 + 1e-9
	state.time_since_grounded = 0.123456789


func _test_bot_stays_unrounded(bot_session: int) -> void:
	print("")
	_section("[a bot (owner 0) keeps its unrounded state after a pull]")
	var behaviour: FcPlayerNet = _server_bridge.behaviour_for(bot_session)
	_check(behaviour != null and behaviour.identity != null, "the bot has a net behaviour")
	_check(behaviour.identity.owner_peer_id == 0 and behaviour.identity.is_authoritative,
		"owned by the server, which is authoritative")
	_check(not behaviour.identity.is_predicted(), "and predicted by nobody")
	var state := behaviour.player.controller.state
	_load_state(state)
	behaviour.pull()
	_check(behaviour.net_exact.is_empty(), "the pull leaves a bot without an exact copy (nobody predicts it)")
	_check(state.position.x == _awkward().x and state.position.y == _awkward().y and state.position.z == _awkward().z,
		"position is untouched by the pull", str(state.position))
	_check(state.stamina == 77.7 + 1e-9 and state.time_since_grounded == 0.123456789,
		"and so are stamina and the jump timer")
	_done()


func _test_peer_owned_rounds_identically() -> void:
	print("")
	_section("[a peer-owned player is rounded on the server and on its owning client alike]")
	var session := int(_clients[2]["session"])
	var on_server: FcPlayerNet = _server_bridge.behaviour_for(session)
	var on_client: FcPlayerNet = (_clients[2]["bridge"] as FcNetBridge).behaviour_for(session)
	_check(on_server.identity.owner_peer_id == 2 and on_server.identity.is_authoritative, "the server holds peer 2's player as authority")
	_check(on_client.identity.is_predicted(), "and the owning client predicts it")
	var server_state := on_server.player.controller.state
	var client_state := on_client.player.controller.state
	_load_state(server_state)
	_load_state(client_state)
	on_server.pull()
	on_client.pull()
	var want := Vector3(_f32(_awkward().x), _f32(_awkward().y), _f32(_awkward().z))
	_check(server_state.position == want, "the server's state is the float32 copy", str(server_state.position))
	_check(client_state.position == want, "and so is the client's", str(client_state.position))
	_check(server_state.velocity == client_state.velocity, "velocity is identical on both")
	_check(server_state.stamina == client_state.stamina and server_state.stamina == _f32(77.7 + 1e-9),
		"stamina is identical on both, and rounded")
	_check(server_state.time_since_grounded == client_state.time_since_grounded,
		"and the jump timer")
	_check(on_server.net_exact == on_client.net_exact, "the exact copies match bit for bit",
		"%s / %s" % [on_server.net_exact, on_client.net_exact])
	_done()


func _test_replay_stays_consistent() -> void:
	print("")
	_section("[a snapshot replay on the owning client lands on the server's state]")
	var session := int(_clients[2]["session"])
	var on_server: FcPlayerNet = _server_bridge.behaviour_for(session)
	var on_client: FcPlayerNet = (_clients[2]["bridge"] as FcNetBridge).behaviour_for(session)
	var server_state := on_server.player.controller.state
	var client_state := on_client.player.controller.state
	_load_state(server_state)
	on_server.pull()
	# What a snapshot carries: the exact copy. The client rewinds to it, then pulls again for the next tick.
	on_client.net_exact = on_server.net_exact
	var _pushed := GSFpsNetSync.push_exact(client_state, on_client.net_exact)
	_check(client_state.position == server_state.position, "the rewound client position equals the server's")
	_check(client_state.velocity == server_state.velocity, "and velocity")
	_check(client_state.stamina == server_state.stamina, "and stamina")
	on_client.pull()
	_check(client_state.position == server_state.position, "a second pull on the client moves nothing")
	_check(on_client.net_exact == on_server.net_exact, "and the copy it would send is unchanged")
	on_server.pull()
	_check(server_state.position == client_state.position and on_server.net_exact == on_client.net_exact,
		"nor does a second pull on the server")
	_done()


## The replicated fields and the state's own numbers, which is everything a pull writes.
func _pulled(net: FcPlayerNet, names: PackedStringArray) -> Array:
	var out := []
	for field in names:
		var value: Variant = net.get(field)
		out.append(value.duplicate() if value is PackedFloat32Array else value)
	var state := net.player.controller.state
	out.append_array([state._f.duplicate(), state.stamina, state.stamina_delay_left])
	return out


func _put_back(net: FcPlayerNet, names: PackedStringArray, was: Array) -> void:
	for i in names.size():
		net.set(names[i], was[i])
	var state := net.player.controller.state
	state._f = was[names.size()].duplicate()
	state.stamina = was[names.size() + 1]
	state.stamina_delay_left = was[names.size() + 2]
	state.mark_dirty()


func _test_own_pull_matches_script() -> void:
	print("")
	_section("[the predicting client's pull is one gs-sim call, to the bit the script's]")
	var session := int(_clients[2]["session"])
	var net: FcPlayerNet = (_clients[2]["bridge"] as FcNetBridge).behaviour_for(session)
	var names := PackedStringArray()
	for property in net.get_property_list():
		if str(property.name).begins_with("net_") and property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			names.append(property.name)
	_check(names.size() > 20, "every replicated field is compared", str(names.size()))
	var rng := RandomNumberGenerator.new()
	rng.seed = 1227
	var state := net.player.controller.state
	var rig: Object = net.player.weapons
	var slot: Object = rig.arsenal.current()
	var enabled := FcNetPullNative.enabled
	var own := FcNetPullOwn.native
	var native := 0
	var apart := ""
	for i in OWN_PULLS:
		# Every third pull barely moves, so the sub-quantum hold is met as well as passed.
		var reach := 1e-5 if i % 3 == 0 else 20.0
		state.position += Vector3(rng.randf(), rng.randf(), rng.randf()) * reach
		state.velocity += Vector3(rng.randf() - 0.5, rng.randf() - 0.5, rng.randf() - 0.5) * reach
		state.yaw = wrapf(state.yaw + rng.randf() * reach, -PI, PI)
		state.pitch = clampf(state.pitch + (rng.randf() - 0.5) * reach, -1.5, 1.5)
		state.stamina = rng.randf() * 100.0
		state.stamina_delay_left = rng.randf()
		state.time_since_grounded = rng.randf()
		rig.fire_seq += i % 2
		if slot != null:
			slot.magazine = rng.randi() % 30
		var before := _pulled(net, names)
		FcNetPullNative.enabled = false
		net.pull()
		var script := _pulled(net, names)
		_put_back(net, names, before)
		FcNetPullNative.enabled = true
		net.net_carry = -7
		net.net_carry_hi = -7
		if own != null and own.run(net, FcWeaponRoles.wire_ids(), FcPlayerNet.hold_subquantum, GSFpsNetSync.timer_scale):
			native += 1
		else:
			net.pull()
		var got := _pulled(net, names)
		for k in got.size():
			if apart.is_empty() and var_to_bytes(got[k]) != var_to_bytes(script[k]):
				apart = "pull %d, %s: %s, script %s" % [i, names[k] if k < names.size() else "state", got[k], script[k]]
	FcNetPullNative.enabled = enabled
	_check(apart.is_empty(), "the fields and the state are the script's", apart)
	var here := own != null
	_check(native == (OWN_PULLS if here else 0), "every pull ran in the one call" if here else "this gs-sim has no GSSimOwnPull.run: script",
		"%d of %d" % [native, OWN_PULLS])
	_done()

## Counts the engine's own errors while installed (mg-smash-copter's dedicated suite has the
## same class): they go to stderr and change no exit code, so only this makes one fail a run.
class EngineErrors extends Logger:
	var _lock := Mutex.new()
	var _seen := PackedStringArray()

	func _log_error(
		function: String, _file: String, _line: int, code: String, _rationale: String,
		_editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]
	) -> void:
		_lock.lock()
		_seen.append("%s (%s)" % [code, function])
		_lock.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass

	func seen() -> PackedStringArray:
		_lock.lock()
		var out := _seen.duplicate()
		_lock.unlock()
		return out


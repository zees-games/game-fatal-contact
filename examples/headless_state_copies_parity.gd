extends "headless_hitreg_ping.gd"

const FcNetStateMirror := preload("../game/fc_net_state_mirror.gd")

## A client's remote players end every tick the same whether a snapshot is applied by the script hook, by gs-sim's state
## mirror (`cl_native_state_mirror`) or by the mirror with its copy rows (`cl_native_state_copies`), over the hit
## registration suites' server and two clients. Fails when the library mirrors nothing or cannot take the copies.

const COPY_TICKS := 400
const COPY_SECTIONS := 4


func _run() -> void:
	print("game-fatal-contact: remote player state, script against gs-sim's mirror and copies")
	var was := [FcNetStateMirror.enabled, FcNetStateMirror.copies_on]
	var script := await _lane_run(false, false)
	var mirror := await _lane_run(true, false)
	var copies := await _lane_run(true, true)
	FcNetStateMirror.enabled = was[0]
	FcNetStateMirror.copies_on = was[1]
	_section("the three lanes agree")
	_check(script["mirrored"] == 0 and mirror["mirrored"] > 0, "the mirror ran only when switched on (%d hooks)" % mirror["mirrored"])
	_check(copies["mirrored"] > mirror["mirrored"], "the copy rows took more hooks off the script",
		"%d and %d" % [copies["mirrored"], mirror["mirrored"]])
	var lane: PackedStringArray = script["trace"]
	_check(lane.size() == COPY_TICKS and lane[0] != lane[COPY_TICKS - 1], "the remote state changed over the run")
	_check(script["armour"], "a remote player's armour reached the clients")
	_check(script["points"], "a client's own app points, sent to their owner alone, reached it")
	_check(_first_diff(lane, mirror["trace"]) < 0, "the mirror's state is the script's every tick",
		"first differing tick %d" % _first_diff(lane, mirror["trace"]))
	_check(_first_diff(lane, copies["trace"]) < 0, "the copied state is the script's every tick",
		"first differing tick %d" % _first_diff(lane, copies["trace"]))
	_done()
	# The harness's own checks (the build's) are counted as they fall; what is pinned is the sections.
	_report_sections(_entered, _completed, COPY_SECTIONS, _passed + _failed)


func _first_diff(a: PackedStringArray, b: PackedStringArray) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())


func _make_manager(is_server: bool, scope: StringName, peer_id: int) -> GSNetManager:
	var net := super(is_server, scope, peer_id)
	if not is_server:
		FcNetStateMirror.adopt(net.config, true)
	return net


func _lane_run(mirror: bool, copies: bool) -> Dictionary:
	FcNetStateMirror.enabled = mirror
	FcNetStateMirror.copies_on = copies
	_build()
	var trace := PackedStringArray()
	var armour := false
	var points := false
	for t in COPY_TICKS:
		if t % 9 == 4:
			for id: int in [SHOOTER, TARGET]:
				var p := _server_game.player_for(id)
				var n := t / 9 + id
				p.health.armour = float(n % 100)
				p.blinded = n % 2 == 0
				p.challenge = n % 5
				p.challenge_value = n * 7
				p.app_points_on = n % 3 != 0
				p.app_points = n
				p.beacon = n % 4 == 0
				p.flashlight = n % 2 == 1
				p.invulnerable_view = n % 7 == 0
		_step_once(0, false, t, 0)
		# The mirror is bound deferred.
		await get_tree().process_frame
		var row := ""
		for peer_id: int in _clients:
			var remote := TARGET if peer_id == SHOOTER_PEER else SHOOTER
			var p: FcPlayer = (_clients[peer_id]["game"] as FcGame).player_for(remote)
			var state: Object = p.controller.state
			row += var_to_str([p.health.health, p.health.armour, p.blinded, p.challenge, p.challenge_value, p.app_points_on,
				p.app_points, p.beacon, p.flashlight, p.protected_view, p.invulnerable_view, state.position, state.yaw, state.velocity])
			armour = armour or p.health.armour > 0.0
			var own := (_clients[peer_id]["game"] as FcGame).player_for(SHOOTER if peer_id == SHOOTER_PEER else TARGET)
			# Not its challenge: the server game rewrites it on its own timer, so two script runs differ too.
			row += var_to_str([own.blinded, own.app_points_on, own.app_points])
			points = points or own.app_points > 0
		trace.append(row)
	var mirrored := 0
	for peer_id: int in _clients:
		var batch: Object = (_clients[peer_id]["net"] as GSNetManager).interpolator.snapshot_batch
		var native: Object = batch.get(&"_native") if batch != null else null
		if native != null and native.has_method(&"hooks_mirrored") and native.has_method(&"bind_state_copies"):
			mirrored += int(native.call(&"hooks_mirrored"))
		else:
			_check(false, "client %d has a snapshot batch that can mirror and copy" % peer_id)
	await _teardown()
	return {"trace": trace, "mirrored": mirrored, "armour": armour, "points": points}


func _teardown() -> void:
	for child in get_children():
		child.queue_free()
		remove_child(child)
	_server_game = null
	_server_net = null
	_server_bridge = null
	_clients.clear()
	_joins.clear()
	_up.clear()
	_down.clear()
	_drawn_for.clear()
	_last_frame = {}
	_resolved.clear()
	_step = 0
	await get_tree().process_frame

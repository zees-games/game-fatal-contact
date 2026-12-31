extends "lossy_base.gd"

const EXPECTED_CHECKS := 16

## Who the server says is dancing when somebody joins late: a shot, a reload and a walk each end the dance on every
## figure, so none may leave it in the relay's list. A real `GSServer` running `FcModule` and real clients in one process.

var _heard: Array[String] = []


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()
	get_tree().create_timer(300.0).timeout.connect(func() -> void:
		print("FAIL: watchdog, the suite took over 300 s")
		get_tree().quit(1))


func _run() -> void:
	print("game-fatal-contact: a late joiner and the emotes that play")
	GSPaths.remove_tree(DATA)
	Engine.physics_ticks_per_second = TICK_RATE
	var ok := await _boot()
	for label: String in ["A", "B"]:
		if ok:
			var side := await _connect_client(label, _server.config.effective_enet_port())
			ok = _check(side.get("bridge") != null and int(side["session"]) != 0, "client %s connects over ENet" % label, str(side.get("error", "")))
			_clients[label] = side
	if ok:
		await _body(_clients["A"])
	await _teardown()
	GSPaths.remove_tree(DATA)
	_report_sections(_entered, _completed, 2, EXPECTED_CHECKS)


func _teardown() -> void:
	for label in _clients:
		var link: GSClientLink = _clients[label]["link"]
		if link != null and is_instance_valid(link):
			link.disconnect_from_server("test over")
	await get_tree().process_frame
	for label in _clients:
		var side: Node = _clients[label]["side"]
		if side != null and is_instance_valid(side):
			remove_child(side)
			side.queue_free()
	_clients.clear()
	if _relay != null:
		_relay.stop()
	await get_tree().process_frame
	if _server != null and is_instance_valid(_server):
		_server.shutdown("test over")
	if _server_side != null and is_instance_valid(_server_side):
		remove_child(_server_side)
		_server_side.queue_free()
	await get_tree().process_frame


func _client_messages(net: GSNetManager) -> void:
	var _registered := GSGameAvatarActionMessage.register(net)


func _body(a: Dictionary) -> void:
	_section("what ends a looping emote ends it for a late joiner")
	var relay := _module().net.get_meta(GSGameAvatarActionRelay.NET_META, null) as GSGameAvatarActionRelay
	var served := _game.player_for(int(a["session"]))
	var peer := _peer_of("A")
	if not _check(relay != null and served != null and served.weapons != null and served.arsenal != null, "the server has the relay and the player"):
		_done()
		return
	relay.min_interval_sec = 0.0
	var _given := served.arsenal.give(AwWeaponIds.RIFLE)
	var _drawn := served.arsenal.select(AwWeaponIds.big_gun_slot(), _game.current_tick())
	var b_net: GSNetManager = _clients["B"]["net"]
	var _on := b_net.messages.on(GSGameAvatarActionMessage.NAME, func(message: GSNetMessage) -> void: _heard.append((message as GSGameAvatarActionMessage).id))
	var settled := await _until(func() -> bool:
		return served.controller.state.velocity.length() < 0.01 and not served.arsenal.is_switching() and not served.arsenal.is_reloading(), RELIABLE_SECONDS)
	_check(settled, "the player stands with idle hands")

	_check(await _dance(a, relay, peer), "a dance is remembered")
	_check(await _told(relay), "and a late joiner is told of it")

	served.weapons.fire_seq += 1
	_check(not await _told(relay), "a shot ends it: a late joiner is not told")

	_check(await _dance(a, relay, peer), "a second dance is remembered")
	var gun := served.arsenal.current()
	if gun != null:
		gun.magazine = 1
	var began := served.arsenal.begin_reload(_game.current_tick())
	_check(began, "the player reloads", "gun %s, disabled %s, switching %s" % [gun.def.id if gun != null else &"none", served.arsenal.disabled, served.arsenal.is_switching()])
	_check(not await _told(relay), "a reload ends it: a late joiner is not told", "reloading %s, playing %s" % [served.arsenal.is_reloading(), relay._playing.has(peer)])
	var ready := await _until(func() -> bool: return not served.arsenal.is_reloading(), RELIABLE_SECONDS)

	_check(ready and await _dance(a, relay, peer), "a third dance is remembered")
	served.controller.state.position += Vector3(0.5, 0.0, 0.0)
	_check(not await _told(relay), "a walk ends it: a late joiner is not told")
	_done()


## Client A asks for a dance over the wire; whether the server holds it as playing.
func _dance(a: Dictionary, relay: GSGameAvatarActionRelay, peer: int) -> bool:
	var ask := GSGameAvatarActionMessage.new()
	ask.id = "dance"
	var _sent: GSResult = (a["net"] as GSNetManager).send(ask)
	return await _until(func() -> bool: return relay._playing.has(peer), RELIABLE_SECONDS)


## Whether client B hears of a dance when the server tells it what a joiner is told.
func _told(relay: GSGameAvatarActionRelay) -> bool:
	var _asked := await _until(func() -> bool: return not _heard.is_empty(), 1.0)  # the dance's own message, sent to everybody
	_heard.clear()
	relay.tell_playing(_peer_of("B"))
	return await _until(func() -> bool: return not _heard.is_empty(), 1.5)

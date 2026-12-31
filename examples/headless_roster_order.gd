extends "headless_net_base.gd"
## Shots with players who joined after the bots, as in Solo: a human's id sorts before a bot's, so join order and id order
## differ. gs-sim answers weapon lanes and turns by roster index, and a player handed another's answer has his trigger
## taken for a held one and never fires. Every press must fire, and every lane told must be the script's.

const FcWalkRows := preload("../game/fc_walk_rows.gd")
const FcPlayerBody := preload("../game/fc_player_sim.gd")

const BOTS := 12
const PEER := 2
const SESSION := 11
const TICKS := 400
const VERIFY_TICKS := 200
const TAP_EVERY := 16
## Presses the draw and the last command in flight may eat.
const SLACK := 4

var _pressing := false
var _presses: int = 0
## The last tick a press was counted on: _pump asks twice a tick, for the server and for the client.
var _press_tick: int = -1


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	_build_server()
	for b in range(BOTS):
		var _id := _server_bridge.add_bot("order%d" % b)
	_pump(8)
	_build_client(PEER, SESSION)
	var added: GSResult = _server_bridge.add_player(PEER, SESSION, "Player %d" % PEER)
	_check(added.ok, "the human joins after the bots")
	var bridge: FcNetBridge = _clients[PEER]["bridge"]
	for payload: PackedByteArray in _joins:
		var _joined: Variant = bridge.apply_join(payload)
	# Before any snapshot, as _join_everyone has it: a client that has not paired the toys stops reading at the first.
	_deliver_event(PEER, FcEvents.Kind.TOYS, _server_bridge.get("_toys_body"))
	_quiet_client_toys(PEER)
	_pump(96)
	var player: FcPlayer = _server_bridge.behaviour_for(SESSION).player

	var _gen := _server_game.roster_generation()
	var ids := _server_game.player_ids()
	var same := ids.size() == _server_game._roster_ids.size() and ids.size() == _server_game._roster.size()
	for i in range(ids.size() if same else 0):
		same = same and ids[i] == _server_game._roster_ids[i] and _server_game._roster[i] == _server_game._players[ids[i]]
	_check(same, "the native roster is in player_ids order")
	_check(int(_server_game._players.keys()[0]) != ids[0], "precondition: the human joined after bots whose ids sort after his")

	# Unhurtable, not topped up: a headshot kills from full inside one tick, and a dead shooter reads as the fault.
	player.health.invulnerable = true
	var passes := FcWalkRows.passes
	_presses = 0
	_pressing = true
	var spent: int = 0
	var weapon: Object = null
	var last: int = 0
	for t in range(TICKS):
		_pump(1)
		var held := player.arsenal.current()
		if held == null:
			continue
		if held == weapon and held.magazine < last:
			spent += last - held.magazine
		weapon = held
		last = held.magazine
		if last <= 2:
			held.magazine = 12
			last = 12
	var pressed := _presses
	var answered := FcWalkRows.passes - passes
	# Apart from the shots: under lane_verify the script's own answer is played, which would hide a wrong lane.
	FcPlayerBody.lane_misses = 0
	FcPlayerBody.lane_told = 0
	FcPlayerBody.lane_verify = true
	for t in range(VERIFY_TICKS):
		_pump(1)
	FcPlayerBody.lane_verify = false
	_pressing = false

	_check(player.health.alive, "precondition: the shooter lived through both passes")
	_check(answered > 0, "precondition: gs-sim answered the walk (%d passes)" % answered)
	_check(pressed > SLACK and spent >= pressed - SLACK, "every press spends a round on the server (%d of %d)" % [spent, pressed])
	_check(FcPlayerBody.lane_told > 0, "precondition: lanes were compared (%d)" % FcPlayerBody.lane_told)
	_check(FcPlayerBody.lane_misses == 0, "every lane told is the script's (%d differ)" % FcPlayerBody.lane_misses)
	_report(16)


func _commands_for(_peer_id: int, tick: int) -> Array:
	var move := GSFpsCommand.new()
	var fire := GSWeaponCommand.new()
	fire.slot = 2
	if _pressing and tick % TAP_EVERY == 0:
		if tick != _press_tick:
			_press_tick = tick
			_presses += 1
		fire.set_button(GSWeaponCommand.BUTTON_ATTACK, true)
	return [move, fire]

extends "headless_settled_parity.gd"
## Where the players look, kept by gs-sim (cvar sv_native_walk_views): the settled suite's match with the net pull's aims, the
## kill view's samples and every player's aim read each tick, off, on and turned over every second, to the bit.

const FcRustTick := preload("../game/fc_rust_tick.gd")
const FcKillViewServer := preload("../game/fc_killview_server.gd")
const FcNetPullBatch := preload("../game/fc_net_pull_batch.gd")
const FcPlayerNet := preload("../game/fc_player_net.gd")
const FcWalkViews := preload("../game/fc_walk_views.gd")

const VIEW_SECTIONS := 1
const VIEW_CHECKS := 8

## Whether the match turns the cvar over each second.
var _turning := false
var _watched: FcGame = null
var _nets: Array = []
var _eyes: FcKillViewServer = null
var _pulled := 0
var _clips := 0


func _run() -> void:
	print("game-fatal-contact: views kept by gs-sim are the script's to the bit")
	_entered += 1
	var was := _cvars()
	var was_views: bool = FcWalkViews.enabled
	_check(FcWalkViews.available(), "GSSimPlayerState API %d keeps the views" % FcWalkViews.API)
	_check(FcWalkRows.available() and FcWalkRows._leaves_ok and FcWalkRows._quiet_leaves_ok and FcWalkSpans.available(), "the walk leaves its settled turns in gs-sim")
	# The walk tells views only when the weapon turns do not follow it: with the Rust tick's turns armed it takes the bodies path.
	var was_rust := FcRustTick.enabled
	FcRustTick.enabled = false
	FcWalkViews.enabled = false
	var script := await _match()
	FcWalkViews.enabled = true
	var kept := await _match()
	_turning = true
	var turned := await _match()
	_turning = false
	FcWalkViews.enabled = was_views
	FcRustTick.enabled = was_rust
	_restore(was)
	_check(script[0].size() == int(SECONDS * TICK_RATE) and _pulled > 0 and _clips > 0, "the match was played, pulled and recorded (%d ticks, %d pulls, %d clips)" % [script[0].size(), _pulled, _clips])
	_check(kept[0] == script[0], "states, aims and samples are the script's to the bit", "first differing tick %d" % _first_diff(script[0], kept[0]))
	_check(turned[0] == script[0], "and with the cvar turned over every second", "first differing tick %d" % _first_diff(script[0], turned[0]))
	_check(script[1] == 0 and script[2] == 0, "with it off no view was told or taken (%d, %d)" % [script[1], script[2]])
	_check(kept[1] > 0 and kept[2] > 0, "with it on both were (%d ticks told, %d views taken)" % [kept[1], kept[2]])
	_check(turned[1] > 0 and turned[1] < kept[1], "turned over, fewer ticks were told (%d)" % turned[1])
	_completed += 1
	_report_sections(_entered, _completed, VIEW_SECTIONS, VIEW_CHECKS)


## One match with every lane on: [digests, ticks told, views taken].
func _match() -> Array:
	var passes: int = FcWalkViews.passes
	var used: int = FcWalkViews.used
	var played := await _play(true, false, true, 1, true, 1)
	_drop()
	return [played[0], FcWalkViews.passes - passes, FcWalkViews.used - used]


func _turn_over(second: int, turn: bool, quiet: bool, walk: int, asks: int) -> void:
	super(second, turn, quiet, walk, asks)
	if _turning:
		FcWalkViews.enabled = second % 2 == 0


func _watch(game: FcGame, players: Array, tick_index: int, row: PackedFloat64Array) -> void:
	if game != _watched:
		_drop()
		_follow(game, players)
	# The pull and the kill view first: asking a player takes his view back.
	_pulled += FcNetPullBatch.pull_all(_nets, tick_index + 1)
	var now := float(tick_index) / TICK_RATE
	_eyes.record(now)
	for net: FcPlayerNet in _nets:
		var aim: Vector3 = net.identity.interest_aim
		row.append_array([aim.x, aim.y, aim.z])
	if tick_index % 16 == 15:
		for p: FcPlayer in players:
			var made := _eyes.ring.clip_for(p.player_id, now - 0.1)
			if made.ok:
				_clips += 1
				var _a := row.append(hash(var_to_str(made.value["f"])))
	for p: FcPlayer in players:
		if p.health.alive:
			var look := p.aim_direction()
			row.append_array([look.x, look.y, look.z])


func _follow(game: FcGame, players: Array) -> void:
	_watched = game
	_eyes = FcKillViewServer.new(game.killview_rules, game)
	for p: FcPlayer in players:
		var net := FcPlayerNet.new()
		net.player = p
		net._bind(GSNetConfig.new())
		var identity := GSNetIdentity.new()
		identity.is_authoritative = true
		identity.owner_peer_id = 0
		net.identity = identity
		_nets.append(net)


func _drop() -> void:
	for net: FcPlayerNet in _nets:
		net.identity.free()
		net.free()
	_nets.clear()
	_eyes = null
	_watched = null

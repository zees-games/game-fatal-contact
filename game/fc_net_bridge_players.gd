extends "fc_net_horde.gd"


const FcPlayer := preload("fc_player.gd")
const FcPlayerNet := preload("fc_player_net.gd")
const FcNetPullBatch := preload("fc_net_pull_batch.gd")
const FcNetUnsent := preload("fc_net_unsent.gd")


const FcBots := preload("fc_bots.gd")
const FcBotThreads := preload("fc_bot_threads.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcKillViewServer := preload("fc_killview_server.gd")
const FcRosterBots := preload("fc_roster_bots.gd")
const FcWalkTold := preload("fc_walk_told.gd")
const FcBotSpacing := preload("fc_bot_spacing.gd")


## Announced a player. Server side: these bytes go to every client.
signal player_announced(payload: PackedByteArray)

## Raised in place of the bots' thinking on every tick [member bots_scripted] is on: write each bot's last_move and last_fire now.
signal bots_due(tick: int)

static var _side_bits: Object = ClassDB.instantiate(&"GSSimFcSideBits")
## The bridge's own tick.
var _bridge_native := GSSimFcBridge.new()
var _signon_roles: Script = FcContent.Roles
var _signon_packs: Script = FcWeaponPacks

## Tools only (tools/motion_course/driver.gd), never set by the game: no bot thinks, [signal bots_due] writes their commands.
var bots_scripted := false


## The most an avatar document may take in a JOIN. Fatal Contact's three slots are about two hundred bytes; the rest is room, and a cap a hostile document cannot talk past.
const AVATAR_BYTES := 1024
## What gs-sim looks at once a tick ([method on_layers_changed]), each owner before what it owns.
const FOLLOWED: PackedStringArray = [
	"net", "net.is_server", "game", "game.horde", "game.horde.spawner", "game.projectiles", "game.drops",
	"game.weapon_drops", "game.knives", "game.vehicles_on", "game.vehicles", "game.vehicles.pads",
	"game.vehicles.pads.revision", "game.map", "game.map.id", "game.map_io", "game.bullet_bridge", "_panes_epoch",
]


## `func(session_id: int) -> GSAvatar`: what a player looks like, asked as they are
## seated and whenever the module re-announces them. Set by the module, which has the
## identity layer; unset or null is the stock figure, which every client derives alike.
var avatar_fn: Callable = Callable()


## player id -> FcPlayerNet, for the ones this process knows about.
var _behaviours: Dictionary = {}
## The id gs-sim's client tick last found this client's own player under.
var _own_id := -1
## Hides the players the server has stopped sending. Client side.
var unsent := FcNetUnsent.new()
## Tells when the game's layers are others, null without gs-sim's class.
var _layer_watch := _make_layer_watch()
## The tick's command table and the bots driven in it, refilled by gs-sim rather than made anew.
var _command_table: Dictionary = {}
var _driven: Array[FcPlayerNet] = []
var _roster_bots := FcRosterBots.new()
var _driven_players: Array[FcPlayer] = []
var _driven_minds: Array[FcBots.Mind] = []


## peer id -> player id.
var _players_by_peer: Dictionary = {}


var _game_ticked_for: int = -1
## The tick every player was pulled for at once (FcNetPullBatch.pull_all): each net's own turn then has nothing left.
var settled_tick: int = -1
var _tick: int = 0


## [code]func(peer: int) -> void[/code]. A peer said READY, server side.
var peer_ready_fn: Callable = Callable()


## Peers whose READY came before their seat ([method add_player]). Server side.
var _ready_unseated: Dictionary = {}


## gs-net's own sends (snapshots, its schema) held back from a peer that has not said READY. Server side.
var unready_held: int = 0

## READY and RESPAWN requests heard between ticks, as [peer_id, kind]; answered at the top of
## [method server_tick]. A request handler runs in the idle frame, and what these start (a spawn and its sight trace) must not query
## the physics space outside the physics step. Server side.
var _tick_asks: Array = []


## Server: records every view and cuts the victims' clips (null until the first tick).
var killview: FcKillViewServer = null


## This tick's confirmed hits, summed: attacker -> victim -> [amount, point, headshot,
## lethal, shot tick or -1]. Server side; sent and cleared after the tick.
var _pending_hits: Dictionary = {}


## Adds a player and makes them a replicated entity. Server side. [param session_id] is the id everything downstream uses: the scoreboard key, combat entity id, damage attribution and loadout key.
## [b]It is not the peer id[/b]: a peer id is reassigned when someone reconnects, and everything keyed by one would go to the next player to join.
func add_player(peer_id: int, session_id: int, display_name: String) -> GSResult:
	if net == null or not net.is_server:
		return GSResult.fail(GSError.CODE_FORBIDDEN, "Only the server adds players.")

	var added := game.add_player(session_id, display_name)

	if not added.ok:
		return added

	# Before registering, not after: the manager only builds snapshots and input buffers for peers it knows, so an entity registered to an unknown peer is one nothing is sent about and nothing can drive. It is silent.
	net.add_peer(peer_id)

	var identity := _build_identity(added.value as FcPlayer, peer_id)
	var registered := net.registry.register(identity, 0, net.clock.tick, net.config)

	if not registered.ok:
		net.remove_peer(peer_id)
		game.remove_player(session_id)
		return registered

	_players_by_peer[peer_id] = session_id

	var player := added.value as FcPlayer

	if player.avatar == null and avatar_fn.is_valid():
		var avatar: Variant = avatar_fn.call(session_id)
		player.avatar = avatar as GSAvatar if avatar is GSAvatar else null

	var payload := join_payload(session_id)
	player_announced.emit(payload)

	# [b]To everybody already in, not only to the next to arrive.[/b] A peer is sent every player when it says READY and nothing else sent a JOIN, so a client never learned of anybody who joined after it.
	# Ready peers only: one that is not ready yet gets the whole roster when it is.
	send_event(0, FcEvents.Kind.JOIN, payload)

	if _ready_unseated.has(peer_id):
		_ready_unseated.erase(peer_id)
		mark_ready(peer_id)
	return GSResult.success(identity)


## Builds the identity and behaviour that make an [FcPlayer] replicate. The behaviour is added before the identity on purpose: [GSNetIdentity] collects its behaviours in [code]_ready[/code] by walking the entity's subtree,
## and one added afterwards would never be found, so the entity would register with nothing to replicate and never move on any other machine.
func _build_identity(player: FcPlayer, peer_id: int) -> GSNetIdentity:
	var behaviour := FcPlayerNet.new()
	behaviour.name = "Net"
	behaviour.player = player
	behaviour.bridge = self
	player.add_child(behaviour)

	var identity := GSNetIdentity.new()
	identity.name = "Identity"
	identity.owner_peer_id = peer_id
	# SHARED, not SERVER: the server stays authoritative and corrects, and the owning client predicts.
	# `GSNetIdentity.is_predicted()` is false for any other authority, so SERVER would mean a client that
	# sees its own movement a full round trip late — noticeable at 80 ms and unplayable at 150.
	identity.authority = GSNetIdentity.Authority.SHARED
	player.add_child(identity)

	_behaviours[player.player_id] = behaviour
	return identity


## Rounds a position the way `net_position` reaches a client, or an invalid Callable.
func _position_wire(other_id: int) -> Callable:
	var other: FcPlayerNet = _behaviours.get(other_id)
	var spec: GSNetVar = other.find_var(&"net_position") if other != null else null
	if spec == null or not spec.has_method(&"wire_value"):
		return Callable()
	return Callable(spec, &"wire_value")


## Prints what [method remote_feet] answered while the two are within 3 m, so a netchaos run
## can line the server's answers up with the client's (`tools/solid_trace.py`).
func _trace_feet(other_id: int, mover: FcPlayerNet, tick: int, lag: float, at: Variant) -> void:
	var other: FcPlayerNet = _behaviours.get(other_id)
	if mover.player == null or other == null or other.player == null:
		return
	var from: Vector3 = mover.player.controller.state.position
	var now: Vector3 = other.player.controller.state.position
	var feet: Vector3 = at if at is Vector3 else now
	if Vector2(feet.x - from.x, feet.z - from.z).length() > 3.0:
		return
	var newest := -1
	var near := ""
	var view := floori(float(tick) - lag)
	if net.is_server:
		for k in range(view - 2, view + 3):
			var p: Variant = game.unlag_position_at(other_id, float(k))
			near += " %d:%s" % [k, ("%.3f" % (p as Vector3).x) if p is Vector3 else "-"]
	elif other.identity != null:
		newest = net.interpolator.newest_tick(other.identity.net_id)
		for sample: Dictionary in net.interpolator.track_samples(other.identity.net_id):
			if absi(int(sample["tick"]) - view) <= 4:
				var p: Variant = (sample["values"] as Dictionary).get(&"net_position")
				near += " %d:%s" % [int(sample["tick"]), ("%.3f" % (p as Vector3).x) if p is Vector3 else "-"]
	print("SOLIDTRACE %s t=%d mover=%d other=%d lag=%.2f raw=%.2f null=%d feet=%.3f,%.3f,%.3f mover_at=%.3f,%.3f,%.3f newest=%d near=%s" % [
		"S" if net.is_server else "C", tick, mover.player.player_id, other_id, lag, mover.last_view_lag,
		1 if at == null else 0, feet.x, feet.y, feet.z, from.x, from.y, from.z, newest, near])


## Drops a peer's player from the game and from replication.
func remove_peer(peer_id: int) -> void:
	# A peer that said READY and left before its seat: a peer id is reused, and a stale entry
	# would answer the next owner's seat with a signon before it has asked.
	_ready_unseated.erase(peer_id)
	_tick_asks = _tick_asks.filter(func(ask: Array) -> bool: return int(ask[0]) != peer_id)

	if not _players_by_peer.has(peer_id):
		return

	var session_id := int(_players_by_peer[peer_id])
	_players_by_peer.erase(peer_id)
	_behaviours.erase(session_id)
	_ready_peers.erase(peer_id)
	if quiet_peers != null:
		quiet_peers.forget(peer_id)
	if game != null and game.map_io != null:
		game.map_io.remove_peer(peer_id)
	if killview != null:
		killview.forget(session_id)

	# Announced BEFORE the entity is unregistered, and to everybody still here. A client that is only told
	# an entity stopped arriving in snapshots has no way to tell that from a player who walked out of its
	# interest rectangle, so it would leave a body standing in Fatal Contact for ever.
	if net != null and net.is_server:
		send_event(0, FcEvents.Kind.LEAVE, FcEvents.write_leave(session_id))

	if net != null:
		if net.is_server:
			# Releases the peer's entities, its input buffer and its acknowledgement
			# record in one place, so nothing is left keyed by a peer id that the
			# next player to connect will be given.
			net.remove_peer(peer_id)
		else:
			for identity in net.registry.take_owned_by(peer_id):
				net.registry.unregister(identity.net_id)

	game.remove_player(session_id)


## Where a bot's session id starts. Far above any userid gs-server hands out (they count up
## from 1 for the life of the process), and far below the entity table's ids (10^12), so a
## bot's id is a player id like anybody's and can never be a person's.
const BOT_SESSION_BASE := FcGame.BOT_SESSION_BASE
var _bot_minds: Dictionary = {}
var _next_bot := 0

## The bullet bridge this bridge last connected to. See [method _watch_bullets].
var _watched_bullets: GSWeaponBulletBridge = null


## The mover world this bridge last sent to (a map change builds a new one).
var _watched_map_io: Node = null


## The tick rate the movers' state was last sent at.
var _map_state_rate := 0


## Hands a map's mover state to the peers that are ready, and again to all of them when a map change builds a new world or the server
## changes its tick rate: the state counts ticks, so what was sent before means other seconds now.
func _watch_map_io() -> void:
	if net == null or not net.is_server or game == null or (game.map_io == _live_map_io() and game.tick_rate == _map_state_rate):
		return
	_map_state_rate = game.tick_rate
	_watched_map_io = game.map_io
	if _watched_map_io == null:
		return
	_watched_map_io.transport.raw_send = _send_map_state
	for peer in _ready_peers:
		_watched_map_io.world.remove_peer(int(peer))
		_watched_map_io.add_peer(int(peer))


func _live_map_io() -> Node:
	return _watched_map_io if is_instance_valid(_watched_map_io) else null


## Follows whichever projectile layer the game has, and tells every client about each launch. Server
## side, every tick, because a map change builds a new one. The bullet bridge a map change rebuilds, so
## checked every tick. Sends nothing while sv_ballistics is 0, because nothing is then spawned.
func _watch_bullets() -> void:
	if net == null or not net.is_server or game == null:
		return
	var bridge := game.bullet_bridge
	if bridge == _watched_bullets:
		return
	_watched_bullets = bridge
	if bridge == null:
		return
	bridge.bullet_spawned.connect(_on_bullet_spawned)
	bridge.bullets.hit.connect(_on_bullet_hit)
	bridge.bullets.expired.connect(_on_bullet_ended)


static func _make_layer_watch() -> Object:
	if not GSSim.has(&"layer_watch"):
		return null
	var watch: Object = ClassDB.instantiate(&"GSSimLayerWatch")
	var known: bool = watch.watch(FOLLOWED, PackedStringArray(["gs_map_glass"]), PackedStringArray(["arena_props"]))
	return watch if known else null


## Follows the layers the game has now: a map, a mode or the first tick made or dropped one.
func on_layers_changed() -> void:
	_watch_horde()
	_watch_projectiles()
	_watch_drops()
	_watch_weapon_drops()
	_watch_knives()
	_watch_panes()
	_watch_map_io()
	_watch_bullets()


## The last sides text sent to everybody.
var _teams_wire := ""
## The two messages below out of the scoreboard's native table.
var _score_wire := FcScoreWire.new()


## The last SCORE body sent to everybody.
var _scores_wire := PackedByteArray()

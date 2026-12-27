extends "fc_net_bridge_events.gd"
## The horde's monsters as replicated entities: the server's half and the tables both halves keep.
## Split out of fc_net_bridge_players.gd for file size; the client's mirrors are built in fc_net_bridge_link.gd.

const FcNpcNet := preload("fc_npc_net.gd")


## Monsters this server replicates: instance id -> their [FcNpcNet]. Server side.
var _monster_nets: Dictionary = {}


## Monsters this client draws: net id -> their [FcNpcNet]. Client side.
var _monster_mirrors: Dictionary = {}


## The horde spawner whose signals this bridge is connected to. A mode change builds a new
## horde, so this is checked every tick rather than connected once.
var _watched_spawner: GSNpcSpawner = null


## Where a client's monster mirrors live.
var _monster_world: Node3D = null


## Follows whichever horde the game has. Server side. [b]Every tick, not once.[/b] The horde is built by a mode that has one and torn down by a mode change to one that does not (`FcGame._reconcile_world_layers`),
## so a bridge that connected at attach would miss every horde after the first, and one connected at a mode change would need the game to tell it, a second thing to forget.
func _watch_horde() -> void:
	if net == null or not net.is_server or game == null:
		return

	var spawner: GSNpcSpawner = game.horde.spawner if game.horde != null else null

	if spawner == _watched_spawner:
		return

	if _watched_spawner != null and is_instance_valid(_watched_spawner):
		if _watched_spawner.spawned.is_connected(_on_monster_spawned):
			_watched_spawner.spawned.disconnect(_on_monster_spawned)
		if _watched_spawner.removed.is_connected(_on_monster_removed):
			_watched_spawner.removed.disconnect(_on_monster_removed)

	# A horde that went took its monsters with it; their entities go too.
	for instance_id in _monster_nets.keys():
		_forget_monster(int(instance_id))

	_watched_spawner = spawner

	if spawner == null:
		return

	spawner.spawned.connect(_on_monster_spawned)
	spawner.removed.connect(_on_monster_removed)

	for npc in spawner.all_npcs():
		_on_monster_spawned(npc)


func _on_monster_spawned(npc: GSNpcInstance) -> void:
	var body := npc.node as Node3D

	if body == null or net == null or _monster_nets.has(npc.instance_id):
		return

	var behaviour := FcNpcNet.new()
	behaviour.name = "Net"
	behaviour.npc = npc
	behaviour.body = body
	body.add_child(behaviour)

	var identity := GSNetIdentity.new()
	identity.name = "Identity"
	identity.owner_peer_id = 0
	identity.authority = GSNetIdentity.Authority.SERVER
	# Relevant to everybody, whatever the interest grid's radius says: Fatal Contact is sixty metres across, a gunner fires from eighteen and a horde arrives from anywhere,
	# and culling by distance announced a monster twenty-five metres away and never sent it a snapshot (drawn frozen where it spawned).
	identity.always_relevant = true
	body.add_child(identity)

	var registered := net.registry.register(identity, 0, net.clock.tick, net.config)

	if not registered.ok:
		GSLog.warn(CHANNEL, "could not replicate a monster", {"error": str(registered.error)})
		return

	_monster_nets[npc.instance_id] = behaviour
	FcNpcNet.pull_now(behaviour)
	send_event(0, FcEvents.Kind.NPC, FcEvents.write_npc(
		identity.net_id, npc.def.id, body.global_position
	))


func _on_monster_removed(npc: GSNpcInstance, _reason: StringName) -> void:
	_forget_monster(npc.instance_id)


func _forget_monster(instance_id: int) -> void:
	var behaviour: FcNpcNet = _monster_nets.get(instance_id)
	_monster_nets.erase(instance_id)

	if behaviour == null or behaviour.identity == null or net == null:
		return

	var net_id: int = behaviour.identity.net_id
	net.registry.unregister(net_id)
	send_event(0, FcEvents.Kind.NPC_GONE, FcEvents.write_npc_gone(net_id))


## Tells a joiner of every monster alive now.
func _send_monsters_signon(peer_id: int) -> void:
	# Every monster already in the arena. A client joining a horde in progress would
	# otherwise be hurt by monsters it was never told about.
	for instance_id in _monster_nets.keys():
		var monster: FcNpcNet = _monster_nets[instance_id]
		if monster.identity != null and monster.npc != null and monster.npc.is_alive():
			send_event(peer_id, FcEvents.Kind.NPC, FcEvents.write_npc(
				monster.identity.net_id, monster.npc.def.id, monster.npc.position()
			))

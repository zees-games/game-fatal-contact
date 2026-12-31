extends "fc_net_bridge_events.gd"
## The horde's monsters as replicated entities: the server's half and the tables both halves keep.
## Split out of fc_net_bridge_players.gd for file size; the client's mirrors are built in fc_net_bridge_link.gd.

const FcNpcNet := preload("fc_npc_net.gd")
var _monster_type: Script = FcNpcNet
var _monster_catalogue: Script = preload("fc_npcs.gd")


## Monsters this server replicates: instance id -> their [FcNpcNet]. Server side.
var _monster_nets: Dictionary = {}


## Monsters this client draws: net id -> their [FcNpcNet]. Client side.
var _monster_mirrors: Dictionary = {}


## The horde spawner whose signals this bridge is connected to. A mode change builds a new
## horde, so this is checked every tick rather than connected once.
var _watched_spawner: GSNpcSpawner = null


## Where a client's monster mirrors live.
var _monster_world: Node3D = null

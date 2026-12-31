extends GSNetBehaviour

## A monster over the wire: where it is, which way it faces, how hurt it is, what it is doing.
##
## gs-npc's [GSNpcNetSync] fields, on this game's net behaviour — the split that addon
## exists to make, since gs-npc cannot name gs-net. Server-authoritative and never
## predicted: a monster's position comes out of a navigation graph and a brain, neither of
## which a client could reproduce, so the client interpolates and draws.
##
## [b]Monsters were not replicated at all before this.[/b] The horde ran on the server and a
## connected player was hurt by monsters they could not see; only an offline game or a
## listen server ever showed one.

## The server's row. Null on a client.
var npc: GSNpcInstance = null

## The body this moves: the server's monster, or a client's mirror of it.
var body: Node3D = null

var net_x: float = 0.0
var net_y: float = 0.0
var net_z: float = 0.0
var net_yaw: int = 0
var net_health: int = 0
var net_state: int = 0
var _npc_specs: Script = GSNpcNetSync

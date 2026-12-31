extends GSSimFcTransportNode
## The map's toys on the wire, the base of [FcNetBridge] (split off for length). It owns
## the game and net the bridge binds, and reaches `send_event` by name since that is declared below.

const CHANNEL := "arena.net"
const FcEvents := preload("fc_events.gd")
const FcGame := preload("fc_game.gd")
const FcToyNet := preload("fc_toy_net.gd")

var game: FcGame = null
var net: GSNetManager = null

# --- Both ends: the map's toys ---------------------------------------------------

## The map's toys on the wire, one behaviour per toy in toy order, and the TOYS event that names
## their net ids (kept for a joiner).
var _toy_type: Script = FcToyNet
var _toy_nets: Array = []
var _toys_body: PackedByteArray = PackedByteArray()

## Client: which map the last TOYS was for. Its mirrors are registered at once and handed their
## toys when this end's toys for that map exist ([method _pair_pending_toys]).
var _toys_map: StringName = &""

## Client: where the mirrors live, which is not under the toys: a client registers them the
## moment TOYS arrives, before its own map may be built, and keeps them through a map change.
var _toy_holder: Node3D = null

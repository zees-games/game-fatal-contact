extends "fc_net_weapon_drops.gd"
## A solo client owns the server process it plays on: its console lines go up and the answers come
## down here. A public server never sets [member host_line_fn], so the ask is dropped there.

const FcHostWire := preload("fc_host_wire.gd")

## Client side: one line of the answer to ask [param seq]; [param done] ends it and [param good] is the result.
signal host_replied(seq: int, done: bool, good: bool, text: String)

## Server side, set only by the solo server process: `(peer_id, seq, line)`.
var host_line_fn: Callable = Callable()
## Server side: the owner paused. The game is not ticked; the link and the snapshots carry on.
var host_paused := false

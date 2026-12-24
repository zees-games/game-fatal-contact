extends RefCounted

## Holds snapshots back from a peer nothing has been heard from. A client in a long frame reads nothing, so 66 snapshots a second fill its receive
## buffer and the kernel then drops match events and acknowledgements too. Counts datagrams, not time: a full server's snapshot is two of them.
## Past the free ones each costs an eighth of the silence. It never stops: a client sends no commands until snapshots have started its clock.

## A client answers every tick, so this many without an answer (0.2 s of a full server, 0.4 s of a small one) is a client that is not running.
const FREE_DATAGRAMS := 24
const SILENCE_SHARE := 8
## The payload that still fits one datagram of ENet's.
const DATAGRAM_BYTES := 1350

## Snapshot packets left out so far, for all peers.
var held := 0

var _peers: Dictionary[int, Peer] = {}


class Peer:
	extends RefCounted
	var heard_usec := 0
	## Datagrams sent since then.
	var unanswered := 0
	## The last tick asked about, its answer, when it was let through and the datagrams it took.
	var tick := -1
	var let_through := true
	var sent_usec := 0
	var sent_datagrams := 0


## Something came from [param peer_id], or it has just been let in.
func heard(peer_id: int, now_usec: int) -> void:
	var peer: Peer = _peers.get(peer_id)
	if peer == null:
		peer = Peer.new()
		_peers[peer_id] = peer
	peer.heard_usec = now_usec
	peer.unanswered = 0


## The peer left; its id may be used again.
func forget(peer_id: int) -> void:
	var _known := _peers.erase(peer_id)


## Whether a snapshot packet of [param tick], [param bytes] long, goes to [param peer_id] now. All the packets of one tick get the same answer: a part
## of a split snapshot is no use alone. A peer never heard of is not held.
func lets(peer_id: int, tick: int, now_usec: int, bytes: int) -> bool:
	var peer: Peer = _peers.get(peer_id)
	if peer == null:
		return true
	if peer.tick != tick:
		peer.tick = tick
		var wait := (now_usec - peer.heard_usec) / SILENCE_SHARE * peer.sent_datagrams
		peer.let_through = peer.unanswered < FREE_DATAGRAMS or now_usec - peer.sent_usec >= wait
		if peer.let_through:
			peer.sent_usec = now_usec
			peer.sent_datagrams = 0
	if not peer.let_through:
		held += 1
		return false
	var datagrams := 1 + bytes / DATAGRAM_BYTES
	peer.sent_datagrams += datagrams
	peer.unanswered += datagrams
	return true

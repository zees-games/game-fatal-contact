extends RefCounted

## The tail of the wire format (toys, awards, killview) and the helpers it shares with
## [code]fc_events.gd[/code], which extends this file so every caller's path is unchanged.

const NPC_ID_BYTES := 64


# toys

static func write_toys(map_id: StringName, net_ids: PackedInt64Array) -> PackedByteArray:
	return GSSimFcEventWire.write_toys(map_id, net_ids)


static func read_toys(r: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_toys(r)


# award

## Bits a medal index occupies. Five is thirty-two medals; there are eleven.
const MEDAL_BITS := 5

## At most this many medals on one kill. The rules can give eight at once (a first-blood
## no-scope headshot long-shot revenge shutdown triple kill that made a nemesis); a reader
## that met more would be reading something that is not an AWARD.
const MEDALS_MAX := 12


static func write_award(
	killer_id: int, victim_id: int, points: int, streak: int, medals: Array
) -> PackedByteArray:
	return GSSimFcEventWire.write_award(killer_id, victim_id, points, streak, medals)


static func read_award(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_award(reader)


# killview

## Most bytes a KILLVIEW body ([method GSKillViewClip.pack]) may take: the event body's cap, less its framing.
const KILLVIEW_BYTES := 15000

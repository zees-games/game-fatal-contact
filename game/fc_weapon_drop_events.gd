extends RefCounted
## The wire format of the WEAPON_DROP and WEAPON_SETTLED events, split from FcEvents; WEAPON_GONE reuses its taken pair.

static func write_weapon_drop(id: int, weapon_index: int, magazine: int, reserve: int, at: Transform3D, velocity: Vector3, seconds: float, rest: bool, team: int = 0) -> PackedByteArray:
	return GSSimFcEventWire.write_weapon_drop(id, weapon_index, magazine, reserve, at, velocity, seconds, rest, team)


static func read_weapon_drop(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_weapon_drop(reader)


static func write_weapon_settled(id: int, at: Transform3D) -> PackedByteArray:
	return GSSimFcEventWire.write_weapon_settled(id, at)


static func read_weapon_settled(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_weapon_settled(reader)

extends RefCounted

## fc-weapons' modern roster, where the pack has one (an older pack has none): each of those guns borrows a core
## gun's model, so whatever Fatal Contact keys by core weapon id (icon, hands, bot style, hole) asks for that one.

static var _stands: Dictionary[StringName, StringName] = {}


static func _roster() -> GDScript:
	var pack: GDScript = AwWeaponPack
	return pack.get_script_constant_map().get("Modern") as GDScript


static func ids() -> Array[StringName]:
	var roster := _roster()
	var out: Array[StringName] = []
	if roster != null:
		out.assign(roster.call("ids"))
	return out


static func has(id: StringName) -> bool:
	return stand(id) != id


## The core gun [param id] borrows from; any other id comes back unchanged. Kept, as bullet holes ask per hit.
static func stand(id: StringName) -> StringName:
	var known: Variant = _stands.get(id)
	if known != null:
		return known
	var roster := _roster()
	var out: StringName = roster.call("resolve", id) if roster != null else id
	_stands[id] = out
	return out

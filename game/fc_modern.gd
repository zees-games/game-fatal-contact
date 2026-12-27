extends RefCounted

## fc-weapons' modern roster, where the pack has one (an older pack has none): each of those guns borrows a core
## gun's model, so whatever Fatal Contact keys by core weapon id (icon, hands, bot style, hole) asks for that one.

static func _pack_roster() -> GDScript:
	var pack: GDScript = AwWeaponPack
	return pack.get_script_constant_map().get("Modern") as GDScript


static func ids() -> Array[StringName]:
	var roster := _pack_roster()
	var out: Array[StringName] = []
	if roster != null:
		out.assign(roster.call("ids"))
	return out


## The core gun [param id] borrows from; any other id comes back unchanged. Menus, rules and table set up only:
## hot code reads a table [method register_modern] filled.
static func borrowed_gun(id: StringName) -> StringName:
	var roster := _pack_roster()
	return roster.call("resolve", id) if roster != null else id


## A copy of [param table] (keyed by core weapon id) with each modern gun, plain or `aw_`, given its stand-in's
## entry, so hot code does one lookup and never asks the roster. The table's own entries win.
static func register_modern(table: Dictionary) -> Dictionary:
	var out := table.duplicate()
	for id: StringName in ids():
		var borrowed := borrowed_gun(id)
		if not table.has(borrowed):
			continue
		for key: StringName in [id, StringName("aw_%s" % id)]:
			if not out.has(key):
				out[key] = table[borrowed]
	return out

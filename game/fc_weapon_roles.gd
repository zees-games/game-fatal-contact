extends RefCounted

## Which weapon fills each of this game's roles, and which weapon packs add weapons. The game names a role (melee,
## secondary, primary, heavy, thrown), never a pack: any addon with `spawn_provider.gd` and a static `weapon_defs()`
## can fill them, so a zz pack can drive Fatal Contact and, the other way, fc-weapons can drive Zombie Zone.
##
## `weapons.own` (fc-weapons) is the game's whole gun set under plain ids and is always registered first; `weapons.packs`
## names the packs that join after it, prefixed. The default names none: an extra pack is something a player subscribes to in
## the Workshop (`fc_weapon_packs.gd` finds it mounted) or an operator lists, never a side effect of its folder being there. A
## missing own pack is an error: Fatal Contact then has no weapons. Tuned in `cfg/addon/game_fatal_contact_weapons/*.yml`
## (gs-core's GSAddonConfig, so an operator's cfg/server tier wins).

const Packs := preload("fc_weapon_packs.gd")

const WeaponSet := preload("fc_weapon_set.gd")
const CHANNEL := "arena.roles"
const ADDON := "game_fatal_contact_weapons"
const PROVIDER := "spawn_provider.gd"
const SOURCE_PREFIX := "arenapack:"
## The most weapons that have a number: one bit each in the two carry words (`FcContent.CARRY_WIRE_BITS`); the
## weapon index itself has room for more (`FcContent.WEAPON_INDEX_BITS`).
const MAX_WIRE_IDS := 126
const OFF_ARG := "--arena-no-weapon-packs"

## Role -> the arsenal slot it fills (the pack's own `slot` decides, not its tags, which no two packs agree on).
static func role_slot(role: StringName) -> int:
	use_layout()
	match role:
		&"melee":
			return AwWeaponIds.SLOT_MELEE
		&"secondary":
			return AwWeaponIds.SLOT_SIDEARM
		&"primary":
			return AwWeaponIds.SLOT_PRIMARY
		&"heavy":
			return AwWeaponIds.big_gun_slot()
	return AwWeaponIds.thrown_slot()


const ROLES: Array[StringName] = [&"melee", &"secondary", &"primary", &"heavy", &"thrown"]


## Grenades on key 4 and heavies on 5; must run before any weapon table is built, on both ends.
static func use_layout() -> void:
	AwWeaponIds.use_thrown_before_heavy()

## Role -> the weapon that fills it when no pack does; its short name also picks a pack's `<prefix>_pistol` first.
const ROLE_DEFAULT := {
	&"melee": AwWeaponIds.KNIFE,
	&"secondary": AwWeaponIds.PISTOL,
	&"primary": AwWeaponIds.RIFLE,
	&"heavy": AwWeaponIds.LAUNCHER,
	&"thrown": AwWeaponIds.FRAG,
}

const AW_PREFIX := "aw_"
## Weapons Fatal Contact carried before fc-weapons owned the set, to what replaces them.
const RETIRED := {
	&"fists": &"knife", &"shiv": &"knife", &"hatchet": &"knife", &"mallet": &"knife", &"pickaxe": &"knife", &"spade": &"knife",
}

const DEFAULTS := {
	"weapons": {
		# Pack folders under res://addons whose weapons join the own pack's (the WW2 set: ["fc_weapons_ww2"]); a missing
		# one is skipped. A subscribed Workshop pack joins without being named here.
		"packs": ["fc_weapons"],
		# The pack that owns the plain ids (`rifle`, not `aw_rifle`): the game's own set, registered first.
		"own": "fc_weapons",
		# Weapon ids kept out of the catalogue.
		"exclude": [],
		# role -> weapon id, over the automatic choice (the first enabled pack's weapon for that slot).
		"roles": {},
	},
}

static var root: String = "res://addons"
static var config: Dictionary = DEFAULTS.duplicate(true)
## Pack folders registered by the last [method scan], in order.
static var packs: PackedStringArray = PackedStringArray()
## Weapon ids packs added, in registration order (the own pack's first).
static var pack_ids: Array[StringName] = []
## The pack registered under plain ids in the last [method scan], or "" when it is missing.
static var own_pack: String = ""
static var _own_script: GDScript = null
## The pair [WeaponSet] gave the last [method scan]; what a server replicates.
static var applied: Dictionary = {}
## Own-pack ids out of play (WW2 replaces them) -> the weapon standing in for each.
static var hidden: Dictionary = {}
static var _extra_ids: Array[StringName] = []
static var _modern_off := false
## The providers of the packs that joined after the own pack, in the order of [member packs].
static var _extra_scripts: Array[GDScript] = []
static var _classed: Array[StringName] = []
static var _by_role: Dictionary = {}
static var _sources: Array[StringName] = []
## Overrides `weapons.packs` when not empty (tests and a console).
static var force_packs: Array = []
## The packs the server this client is on said it runs (see [method follow]); empty when nobody told.
static var _told: PackedStringArray = PackedStringArray()
static var _scanned := false
## Bumped by every [method clear]; caches of the weapon table compare it to know the pack set changed.
static var generation := 0


## Registers the packs named in `weapons.packs` and settles every role. Safe to call again; both ends call it, so both hold one list.
static func scan(from: String = "") -> void:
	use_layout()
	clear()
	_scanned = true

	var res := GSAddonConfig.load_dir(ADDON, DEFAULTS)
	config = res.value if res.ok else DEFAULTS.duplicate(true)

	if not res.ok:
		GSLog.warn(CHANNEL, "the weapon pack settings do not load, defaults used", {"why": res.error.message})

	var base := from if from != "" else root
	var mounted := Packs.mounted(PROVIDER)
	var wanted := _wanted(base, mounted)
	var excluded: Array = GSAddonConfig.get_value(config, "weapons.exclude", [])
	var own := str(GSAddonConfig.get_value(config, "weapons.own", ""))
	var dirs := AwPackScan.provider_dirs(base, PROVIDER)

	var own_script: GDScript = null
	mounted.erase(own)

	# By folder name wherever a pack lies, so two ends with the same packs register them in one order.
	for dir: String in mounted:
		if not dirs.has(dir):
			dirs.append(dir)
	dirs.sort()
	wanted = _choose_set(wanted, dirs)

	if own != "" and dirs.has(own):
		own_script = AwPackScan.load_provider(CHANNEL, own, base.path_join(own).path_join(PROVIDER), true)

	if own_script != null and own_script.has_method(&"set_id_prefix"):
		own_script.call(&"set_id_prefix", "")
		own_pack = own
		_own_script = own_script
		dirs.remove_at(dirs.find(own_pack))
		dirs.insert(0, own_pack)
		wanted = wanted.duplicate()
		wanted.append(own_pack)
	else:
		GSLog.error(CHANNEL, "the game's own weapon pack is missing; Fatal Contact has no weapons", {"pack": own})

	var taken: Array = []
	var numbered := AwWeaponIds.all().duplicate()

	for dir in dirs:
		if not wanted.has(dir):
			continue

		var home: String = mounted.get(dir, base)
		var script := own_script if dir == own_pack else AwPackScan.load_provider(CHANNEL, dir, home.path_join(dir).path_join(PROVIDER), true)

		if script == null:
			continue

		var kept := _keep(dir, AwPackScan.kept(AwPackScan.defs_of(AwWeaponDamage.table(), script), excluded, taken), taken, numbered)

		if kept.is_empty():
			continue

		var source := StringName(SOURCE_PREFIX + dir)
		AwPackSource.register(source, script, Callable(AwPackScan, &"defs_of").bind(script))
		_sources.append(source)
		packs.append(dir)
		if dir != own_pack:
			_extra_scripts.append(script)
		_class_sounds(script, kept)
		GSLog.info(CHANNEL, "weapon pack registered", {"pack": dir, "weapons": kept.size(), "from": home})

	_settle()


## The packs to register, own pack aside: the server's when one told us, else the forced or configured ones and what is
## subscribed. Drops from [param mounted] a pack whose linked folder is named, as that folder is the one to load.
static func _wanted(base: String, mounted: Dictionary) -> Array:
	if not _told.is_empty():
		return Array(_told)
	# The off switch drops the extra packs only; the own pack is the game's weapons.
	if _packs_off():
		GSLog.info(CHANNEL, "extra weapon packs are off", {"arg": OFF_ARG})
		return []
	if not force_packs.is_empty():
		return force_packs
	var named: Array = GSAddonConfig.get_value(config, "weapons.packs", [])
	for pack: Variant in named:
		if ResourceLoader.exists(base.path_join(str(pack)).path_join(PROVIDER)):
			mounted.erase(str(pack))
	return named + mounted.keys()


## [param wanted] after the item settings' say on WW2; sets [member applied]. A listed pack (configured or subscribed) is
## opted in unless its item is turned off, and turning the item on opts in one that is only installed. A forced list or
## the server's is taken as it is.
static func _choose_set(wanted: Array, dirs: PackedStringArray) -> Array:
	var listed := wanted.has(WeaponSet.WW2_DIR)
	var installed := dirs.has(WeaponSet.WW2_DIR)
	applied = WeaponSet.choice(listed, installed)
	if not _told.is_empty() or not force_packs.is_empty() or _packs_off():
		applied["ww2"] = listed and installed
		applied["modern"] = applied["modern"] or not applied["ww2"]
	elif applied["ww2"] != listed:
		wanted = wanted.duplicate()
		if applied["ww2"]:
			wanted.append(WeaponSet.WW2_DIR)
		else:
			wanted.erase(WeaponSet.WW2_DIR)
	_modern_off = not applied["modern"] and applied["ww2"]
	return wanted


static func _packs_off() -> bool:
	return OS.get_cmdline_user_args().has(OFF_ARG) or OS.get_cmdline_args().has(OFF_ARG)


## Lists one pack's weapons, up to the most that have a number, and returns the ids taken.
static func _keep(pack: String, defs: Array, taken: Array, numbered: Array) -> PackedStringArray:
	var kept := PackedStringArray()
	for def: GSWeaponDef in defs:
		if taken.has(def.id):
			continue
		if not numbered.has(def.id):
			if numbered.size() >= MAX_WIRE_IDS:
				GSLog.warn(CHANNEL, "too many weapons, the rest of the pack is left out", {"pack": pack, "weapon": String(def.id), "most": MAX_WIRE_IDS})
				break
			numbered.append(def.id)
		taken.append(def.id)
		pack_ids.append(def.id)
		if pack != own_pack:
			_extra_ids.append(def.id)
		kept.append(String(def.id))
	return kept


static func ensure() -> void:
	if not _scanned or Packs.stale:
		scan()


## Client side: takes the packs the server runs in place of this machine's own choice, so a weapon number means the same
## weapon on both ends. Returns "" when the lists then agree ([param sum] is [method Packs.sum] of the server's), else why not.
static func follow(told: PackedStringArray, sum: int) -> String:
	ensure()
	# The server's set, never this player's item settings: modern stays on unless its RULES say otherwise.
	var modern: bool = WeaponSet.from_server.get("modern", true)
	WeaponSet.from_server = {"modern": modern, "ww2": told.has(WeaponSet.WW2_DIR)}
	var same: bool = told == packs and applied.get("modern") == modern
	# Kept when the lists already agree too: a pack subscribed to while connected must not join this machine's list.
	_told = told.duplicate()
	if not same:
		scan()
	var missing := PackedStringArray()
	for pack: String in told:
		if not packs.has(pack):
			missing.append(pack)
	if not missing.is_empty():
		return "This server uses a weapon pack you do not have: %s." % ", ".join(missing)
	if Packs.sum(wire_ids()) != sum:
		return "This server's weapons differ from yours. Update the game or its weapon packs."
	return ""


## Client side: the modern/WW2 pair the server's RULES name (which of the registered weapons are in play).
static func follow_set(told: Dictionary) -> void:
	WeaponSet.from_server = told.duplicate()
	if _scanned and WeaponSet.served.is_empty() and WeaponSet.choice(false, packs.has(WeaponSet.WW2_DIR)) != applied:
		scan()


## Back to this machine's own choice of packs, for the next session. Nothing while this process serves.
static func unfollow() -> void:
	if not WeaponSet.served.is_empty():
		return
	if _told.is_empty() and WeaponSet.from_server.is_empty():
		return
	_told = PackedStringArray()
	WeaponSet.from_server = {}
	_scanned = false


## A server's boot: its own settings decide the set, and it keeps it until [method stop_serving]. The pack list is held
## too: clients are told it once, at sign-on, so a pack mounted later must not renumber the weapons under them.
static func serve() -> void:
	WeaponSet.served = {}
	unfollow()
	scan()
	WeaponSet.served = applied.duplicate()
	_told = packs.duplicate()


static func stop_serving() -> void:
	WeaponSet.served = {}
	unfollow()


## Gives each of a pack's guns the sound class it names (a provider's `sound_classes()`), so its lmg is not the rifle.
static func _class_sounds(script: GDScript, kept: PackedStringArray) -> void:
	if not script.has_method(&"sound_classes"):
		return

	var classes: Dictionary = script.call(&"sound_classes")

	for id: StringName in classes:
		if kept.has(String(id)):
			AwWeaponSound.set_class(id, classes[id])
			_classed.append(id)


static func clear() -> void:
	generation += 1
	for id in _classed:
		AwWeaponSound.set_class(id, &"")

	_classed.clear()
	_extra_scripts.clear()
	_extra_ids.clear()
	hidden.clear()
	applied = {}
	_modern_off = false

	for source in _sources:
		AwPackSource.unregister(source)

	_sources.clear()

	if own_pack != "":
		_own_script.call(&"set_id_prefix", str(_own_script.get_script_constant_map().get("DEFAULT_PREFIX", "aw_")))
		_own_script = null
		own_pack = ""

	packs = PackedStringArray()
	pack_ids.clear()
	_wire_cache = []
	_wire_cache_size = -1
	_by_role.clear()
	config = DEFAULTS.duplicate(true)
	_scanned = false


## The weapon id that fills [param role]; the default when no pack does.
static func resolve(role: StringName) -> StringName:
	ensure()
	return _by_role.get(role, ROLE_DEFAULT.get(role, &""))


## Every id that has a wire number: the append-only [method AwWeaponIds.all] (the own pack reuses them), then the packs' new ones.
static func wire_ids() -> Array[StringName]:
	ensure()
	# Built once per pack set: every player's pull asked for it (a 27-id array, a copy and a scan) each tick.
	# The list only changes when the pack ids do, and a caller only reads it.
	if _wire_cache_size == pack_ids.size() and not _wire_cache.is_empty():
		return _wire_cache
	var out := AwWeaponIds.all().duplicate()

	for id in pack_ids:
		if not out.has(id):
			out.append(id)

	_wire_cache = out
	_wire_cache_size = pack_ids.size()
	_wire_index.clear()
	for i in out.size():
		_wire_index[out[i]] = i
	return out


## Every id's place in [method wire_ids]. Read only.
static func wire_places() -> Dictionary:
	var _ids := wire_ids()
	return _wire_index


## [param id]'s place in [method wire_ids], or -1.
static func wire_index(id: StringName) -> int:
	var _ids := wire_ids()
	return _wire_index.get(id, -1)


static var _wire_cache: Array[StringName] = []
static var _wire_cache_size: int = -1
static var _wire_index: Dictionary = {}


## [param id], or the weapon that stands in for it when it is out of play.
static func stand_in(id: StringName) -> StringName:
	ensure()
	return hidden.get(id, id)


## A list of weapon ids (the gun game order) with stand-ins, each once.
static func ladder(ids: Array) -> Array[String]:
	var out: Array[String] = []
	for id: Variant in ids:
		var now := String(stand_in(StringName(str(id))))
		if not out.has(now):
			out.append(now)
	return out


## Today's id for a weapon id a client remembered: the pack's `aw_` ids and the retired melee weapons.
static func alias(id: StringName) -> StringName:
	ensure()
	var s := String(id)

	if own_pack != "" and s.begins_with(AW_PREFIX) and pack_ids.has(StringName(s.trim_prefix(AW_PREFIX))):
		return stand_in(StringName(s.trim_prefix(AW_PREFIX)))

	return stand_in(RETIRED.get(id, id) if own_pack != "" else id)


## The attachments the packs after the own one bring (a provider's `attachment_defs()`), each fitting only the guns it names.
static func extra_attachments() -> Array[GSWeaponAttachment]:
	ensure()
	var out: Array[GSWeaponAttachment] = []
	for script in _extra_scripts:
		if script.has_method(&"attachment_defs"):
			var defs: Variant = script.call(&"attachment_defs")
			if defs is Array:
				for def: Variant in defs:
					if def is GSWeaponAttachment:
						out.append(def)
	return out


static func describe_lines() -> PackedStringArray:
	var out := PackedStringArray(["weapon packs: %s" % (", ".join(packs) if not packs.is_empty() else "none")])

	for role: StringName in ROLE_DEFAULT:
		out.append("  %s -> %s" % [role, resolve(role)])

	return out


## The slot the layout's remaining specials use (5). No grenade lives there any more; kept for callers that ask.
static func special_slot() -> int:
	use_layout()
	return AwWeaponIds.heavy_slot()


## True for the slot that holds every throwable: grenade slot 4.
static func is_grenade_slot(slot: int) -> bool:
	use_layout()
	return slot == AwWeaponIds.thrown_slot()


## Pins [param def] to the slot its kind belongs in, whatever the pack file asks for: melee 1, sidearms 2,
## EVERY gun 3 (the minigun, beamer and railgun too, which the pack puts in the special slot), EVERY grenade (frag, sticky, flash,
## smoke, incendiary) 4. Both [method weapons] and the role picker call it.
static func normalise_slot(def: GSWeaponDef) -> void:
	use_layout()
	if def.slot <= AwWeaponIds.SLOT_SIDEARM:
		return
	if def.tags.has(&"thrown"):
		def.slot = AwWeaponIds.thrown_slot()
	else:
		def.slot = AwWeaponIds.SLOT_PRIMARY


static func _settle() -> void:
	var by_id := {}
	# Before slots are normalised: a heavy's own slot is how its stand-in is found.
	var kinds := {}

	for def in AwWeaponCatalogue.weapons(AwWeaponDamage.table()):
		kinds[def.id] = def.slot
		# The railgun (charge rifle) is primary-only, as in `FcContent.weapons`: never a heavy-slot pick, auto or forced.
		normalise_slot(def)
		by_id[def.id] = def

	if _modern_off:
		_hide_own(by_id, kinds)

	var forced: Dictionary = GSAddonConfig.get_value(config, "weapons.roles", {})

	for role: StringName in ROLES:
		var named := StringName(str(forced.get(String(role), "")))

		if named != &"" and by_id.has(named) and not (named == AwWeaponIds.CHARGE_RIFLE and role != &"primary"):
			_by_role[role] = named
			continue

		var pick := _auto(role, by_id)
		pick = hidden.get(pick, pick)

		if pick != &"":
			_by_role[role] = pick


## Takes each own-pack weapon out of play that a joined pack has a stand-in for: the same kind of weapon, else the
## same slot. A slot the joined packs leave empty keeps its modern weapons, so no role is ever without one.
static func _hide_own(by_id: Dictionary, kinds: Dictionary) -> void:
	var seen := {}

	for id in pack_ids:
		if _extra_ids.has(id) or not by_id.has(id):
			continue

		var slot: int = (by_id[id] as GSWeaponDef).slot
		var same: Array[StringName] = []
		var near: Array[StringName] = []

		for other in _extra_ids:
			if not by_id.has(other) or (by_id[other] as GSWeaponDef).slot != slot:
				continue
			near.append(other)
			if kinds[other] == kinds[id]:
				same.append(other)

		var from := same if not same.is_empty() else near

		if from.is_empty():
			continue

		var key: int = kinds[id]
		var turn: int = seen.get(key, 0)
		seen[key] = turn + 1
		hidden[id] = from[turn % from.size()]

	for id: StringName in hidden:
		by_id.erase(id)


## The first registered pack weapon for [param role]'s slot, one called `<prefix>_<default's name>` before the rest.
static func _auto(role: StringName, by_id: Dictionary) -> StringName:
	var named: StringName = ROLE_DEFAULT[role]

	if pack_ids.has(named) and by_id.has(named) and (by_id[named] as GSWeaponDef).slot == role_slot(role):
		return named

	return AwPackRoles.first_for_slot(pack_ids, by_id, role_slot(role), ROLE_DEFAULT[role])

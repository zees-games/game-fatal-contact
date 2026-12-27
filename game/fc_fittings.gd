extends RefCounted
## A player's saved attachments, one fitting per weapon id (they outlive the gun being dropped or the player dying).
## The client saves each pick in its settings and sends the whole set when it joins (Ask.FITTINGS); the server keeps
## it on the player's arsenal and puts it on every gun that arrives. Text form: `m4:optic=x,muzzle=y;ak:`, where a
## weapon with nothing after the colon was stripped bare on purpose. Zombie Zone keeps the same form (zz_fittings.gd).

const SETTING := &"weapon_fittings"
## The setting's length cap; the request that carries it has to fit [constant FcRequest.MAX_BODY].
const MAX_TEXT := 1900
const MAX_WEAPONS := 64
const MAX_MOUNTS := 8
## On the arsenal: the dictionary it is kept wearing.
const WORN_META := &"fc_fittings"
## On the arsenal while a pick is being served, so the old saved fitting is not put back over it.
const HOLD_META := &"fc_fittings_hold"


## Weapon id -> [GSWeaponFitting] from [param text]; malformed parts are skipped.
static func parse(text: String) -> Dictionary:
	var out: Dictionary = {}
	for part in text.substr(0, MAX_TEXT).split(";", false):
		if out.size() >= MAX_WEAPONS:
			break
		var head := part.split(":", true, 1)
		var weapon := head[0].strip_edges() if head.size() == 2 else ""
		if weapon == "":
			continue
		var fitting := GSWeaponFitting.make(StringName(weapon))
		for pair in head[1].split(",", false):
			if fitting.mounts().size() >= MAX_MOUNTS:
				break
			var kv := pair.split("=")
			if kv.size() == 2 and kv[0].strip_edges() != "" and kv[1].strip_edges() != "":
				fitting.fit(StringName(kv[0].strip_edges()), StringName(kv[1].strip_edges()))
		out[fitting.weapon_id] = fitting
	return out


## The inverse of [method parse], newest pick last. Past the caps the oldest picks are left out.
static func format(fittings: Dictionary) -> String:
	var parts := PackedStringArray()
	for id: Variant in fittings:
		var fitting := fittings[id] as GSWeaponFitting
		if fitting == null:
			continue
		var pairs := PackedStringArray()
		for mount in fitting.mounts():
			pairs.append("%s=%s" % [mount, fitting.attachment_on(mount)])
		parts.append("%s:%s" % [id, ",".join(pairs)])
	while not parts.is_empty() and (parts.size() > MAX_WEAPONS or ";".join(parts).to_utf8_buffer().size() > MAX_TEXT):
		parts.remove_at(0)
	return ";".join(parts)


## Puts in [param saved] what the gun in [param slot] will wear after the pick of [param id] on [param mount]
## (`GSWeaponAttachments.toggle`: the fitted id again takes it off). False when the pick is not a legal one.
static func pick(saved: Dictionary, arsenal: GSWeaponArsenal, slot: int, mount: StringName, id: StringName) -> bool:
	if arsenal == null or arsenal.attachments == null or not arsenal.has_slot(slot):
		return false
	var now := arsenal.fitting_at(slot)
	var base := arsenal.catalogue.get_def(now.weapon_id)
	if base == null:
		return false
	var before := saved.get(now.weapon_id) as GSWeaponFitting
	if before != null:
		now = arsenal.attachments.conform(base, before)
	var res := arsenal.attachments.toggle(base, now, mount, id)
	if not res.ok:
		return false
	var _had := saved.erase(base.id)
	saved[base.id] = res.value
	return true


## Keeps [param arsenal] wearing [param fittings] from now on: the guns it holds, and each one given or picked up
## later. Called again, the new set replaces the old one.
static func adopt(arsenal: GSWeaponArsenal, fittings: Dictionary) -> void:
	if arsenal == null:
		return
	if arsenal.has_meta(WORN_META):
		var worn: Dictionary = arsenal.get_meta(WORN_META)
		worn.clear()
		worn.merge(fittings)
	else:
		arsenal.set_meta(WORN_META, fittings.duplicate())
		# A bound static method: a lambda holding the arsenal would keep it alive through its own signal.
		var _connected := arsenal.carried_changed.connect(_wear_given.bind(weakref(arsenal)))
	var _changed := apply_to(arsenal, arsenal.get_meta(WORN_META))


## The fitting now on the gun in [param slot] is the one to keep for it (a pick the server has just served).
static func remember(arsenal: GSWeaponArsenal, slot: int) -> void:
	if arsenal == null or not arsenal.has_slot(slot):
		return
	var now := arsenal.fitting_at(slot)
	if not arsenal.has_meta(WORN_META):
		adopt(arsenal, {now.weapon_id: now})
		return
	var worn: Dictionary = arsenal.get_meta(WORN_META)
	worn[now.weapon_id] = now


## Fits every gun in [param arsenal] that [param fittings] names and does not already wear it, keeping only what the
## catalogue allows. A gun that had a full magazine keeps a full one. Returns how many changed.
static func apply_to(arsenal: GSWeaponArsenal, fittings: Dictionary) -> int:
	if arsenal == null or arsenal.attachments == null or fittings.is_empty() or arsenal.has_meta(HOLD_META):
		return 0
	var changed := 0
	for slot in arsenal.slots():
		var now := arsenal.fitting_at(slot)
		var wanted := fittings.get(now.weapon_id) as GSWeaponFitting
		var base := arsenal.catalogue.get_def(now.weapon_id) if wanted != null else null
		if base == null:
			continue
		var legal := arsenal.attachments.conform(base, wanted)
		if legal.key() == now.key():
			continue
		var held := arsenal.slot_at(slot)
		var full := held.def.uses_magazine() and held.magazine >= held.def.magazine
		if arsenal.fit(slot, legal).ok:
			changed += 1
			if full:
				held.magazine = held.def.magazine
	return changed


static func _wear_given(arsenal_ref: WeakRef) -> void:
	var arsenal := arsenal_ref.get_ref() as GSWeaponArsenal
	if arsenal != null:
		var _changed := apply_to(arsenal, arsenal.get_meta(WORN_META, {}))


static func write_request(text: String) -> PackedByteArray:
	var w := GSNetWriter.new()
	w.write_string(text, MAX_TEXT)
	return w.to_bytes()


## Server: what a client's Ask.FITTINGS says to wear. A cut-off request changes nothing.
static func serve(arsenal: GSWeaponArsenal, reader: GSNetReader) -> void:
	var text := reader.read_string(MAX_TEXT)
	if reader.ok():
		adopt(arsenal, parse(text))

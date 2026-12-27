extends RefCounted

## Where the extra weapon packs come from, for `fc_weapon_roles.gd`: a folder linked under `res://addons` and named in
## `weapons.packs`, or a Workshop pack the player subscribed to (or the server delivered), mounted under its own prefix.
## Mounting is the opt-in, so a mounted pack needs no config line. Also the list a server tells its clients, see [method write].

const FcKnifeEvents := preload("fc_knife_events.gd")

const KIND := &"weapon"
## A told list longer than this is not one a server of ours wrote.
const MAX_PACKS := 64
const MAX_NAME_BYTES := 64

## The content index asked; null is the shared one (a suite sets its own).
static var index: GSContentIndex = null
## True once the mounted packs differ from the ones the last [method mounted] returned.
static var stale := false
static var _seen: Dictionary = {}
static var _watched: GSContentIndex = null
static var _provider := ""


## Pack folder -> the base it lies under, for every pack this session can see that offers weapons and holds [param provider]:
## the `script` its weapon entries name, else any such file in its `addons` folder.
## Two versions of one pack: the one mounted last wins.
static func mounted(provider: String) -> Dictionary:
	_watch()
	_provider = provider
	_seen = _find()
	stale = false
	return _seen.duplicate()


static func _index() -> GSContentIndex:
	return index if index != null else GSContentIndex.shared()


static func _find() -> Dictionary:
	var out := {}
	var from := _index()
	var unnamed := {}
	for entry: GSContentEntry in from.entries(KIND):
		var script := entry.path("script")
		if script.get_file() == _provider:
			var home := script.get_base_dir()
			out[home.get_file()] = home.get_base_dir()
		else:
			unnamed["%s@%s" % [entry.content_id, entry.version]] = true
	if unnamed.is_empty():
		return out
	# A pack whose entries name no script: look through its folders.
	for pack: Dictionary in from.packs():
		if not unnamed.has("%s@%s" % [pack["content_id"], pack["version"]]):
			continue
		var base := str(pack["prefix"]).path_join("addons")
		for dir: String in AwPackScan.provider_dirs(base, _provider):
			out[dir] = base
	return out


static func _watch() -> void:
	var now := _index()
	if _watched == now:
		return
	if _watched != null:
		_watched.pack_added.disconnect(_on_pack_added)
		_watched.session_changed.disconnect(_on_session_changed)
	_watched = now
	now.pack_added.connect(_on_pack_added)
	now.session_changed.connect(_on_session_changed)


static func _on_pack_added(_pack: Dictionary, _entries: Array[GSContentEntry]) -> void:
	stale = stale or _find() != _seen


static func _on_session_changed(_session: StringName) -> void:
	stale = stale or _find() != _seen


## The WEAPON_PACKS sub-kind of the MORE event: the server's packs and [method sum] of its weapon list, sent before any player is described.
static func write(packs: PackedStringArray, ids: Array[StringName]) -> PackedByteArray:
	var w := GSNetWriter.new()
	w.write_varint(FcKnifeEvents.More.WEAPON_PACKS)
	w.write_varint(packs.size())
	for pack: String in packs:
		w.write_string(pack, MAX_NAME_BYTES)
	w.write_varint(sum(ids))
	return w.to_bytes()


## Read after the sub-kind.
static func read(reader: GSNetReader) -> Dictionary:
	var packs := PackedStringArray()
	var count := reader.read_varint()
	if count < 0 or count > MAX_PACKS:
		return {"packs": packs, "sum": 0, "ok": false}
	for i: int in count:
		packs.append(reader.read_string(MAX_NAME_BYTES))
	return {"packs": packs, "sum": reader.read_varint(), "ok": reader.ok()}


## One number for a weapon list in its order: a weapon travels as its place in that list, so both ends need the same one.
static func sum(ids: Array[StringName]) -> int:
	return " ".join(PackedStringArray(ids)).hash()

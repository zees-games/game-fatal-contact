extends GSGameCheckSuite

const FcMap := preload("../maps/fc_map.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcMaps := preload("../game/fc_maps.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcModes := preload("../game/fc_modes.gd")

## The deathmatch and gun game maps (fc-dm-maps, linked at maps/imported_dm): each in maps.json
## is discovered, answers to FcMap.by_id with its author's credit and spawns, and is walked,
## not surfed. Skips (exit 0, says so) without the link, a supported state.
##
## [codeblock]
## godot --headless --path . res://examples/headless_dm_maps.tscn
## [/codeblock]

## Checks _test_solo makes (with _test_dead_maps and part 2), the same on every machine. Both
## report paths add to this one number, so a new solo check is counted once, in one place.
const SOLO_CHECKS := 46
## Checks per present map: four in "every listed map loads" and one in the picker section.
const PER_MAP_CHECKS := 5
## Checks of the linked path that do not depend on the map count: "at least one present" and
## "deathmatch before surf".
const LINKED_FIXED_CHECKS := 2


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	await _test_solo()

	var root := ProjectSettings.globalize_path("res://maps/imported_dm")
	var resolved := _resolve(root)
	var json_path := resolved.get_base_dir().path_join("maps.json")

	if resolved.is_empty() or not FileAccess.file_exists(json_path):
		print("no maps/imported_dm link — nothing more to check (link fc-dm-maps)")
		_report_sections(2, 2, 2, SOLO_CHECKS)
		return

	var listed: Array = JSON.parse_string(FileAccess.get_file_as_string(json_path)).get("maps", [])
	var found := 0
	var entered := 2
	print("-- every listed map loads, credited and walked")

	for entry: Dictionary in listed:
		var id := StringName(str(entry.id))

		if not FcImportedMaps.has(id):
			# Not converted on this machine: reported, not failed (content is delivered, not in git).
			print("  absent here: %s" % id)
			continue

		found += 1
		var map: FcMap = FcMap.by_id(id)
		_check(map != null and map.is_imported() and map.author == str(entry.author),
			"%s is catalogued and credited to %s" % [id, entry.author])
		_check(map != null and map.spawns.size() > 0, "%s has spawns" % id)
		_check(map != null and map.movement_profile == &"", "%s is walked, not surfed" % id)
		# A delivered pack has no local root to fall back on, so the manifest has to say it.
		_check(str(FcImportedMaps.manifest(id).get("movement", "")) == "walk" and FcImportedMaps.movement_of(id) == &"",
			"%s's manifest declares movement walk" % id)

	_check(found > 0, "at least one listed map is present (%d of %d)" % [found, listed.size()])

	print("-- the solo map picker (M) lists them, named for what they are, ahead of the surf maps")
	var rows := FcMaps.menu_rows(FcMaps.catalogue(), &"", FcMode.gun_game_mode(), [])
	var names: Dictionary = {}
	var first_surf := rows.size()
	var last_dm := -1

	for i in rows.size():
		var row: Dictionary = rows[i]
		names[str(row["id"])] = str(row["detail"])
		if row["detail"] == "Combat surf map":
			first_surf = mini(first_surf, i)
		elif str(row["detail"]).ends_with("map") and row["detail"] != "Workshop map":
			last_dm = i

	for want: Dictionary in listed:
		var wid := "map:%s" % want.id
		if FcImportedMaps.has(StringName(str(want.id))):
			_check(names.has(wid) and names[wid] != "Combat surf map", "%s is in the picker, not labelled a surf map" % wid)
	_check(last_dm < first_surf, "deathmatch and gun game maps come before the surf maps")
	# found is the listed maps present here (maps.json filtered by FcImportedMaps.has), so the
	# total follows the linked map list instead of a count fixed when it had a given size.
	_report_sections(entered + 2, entered + 2, 4, SOLO_CHECKS + LINKED_FIXED_CHECKS + PER_MAP_CHECKS * found)


## The version [constant FcMaps.STANDALONE_KEYS] pins [param pack] at ("" when it is not listed).
func _pinned(pack: String) -> String:
	for key in FcMaps.STANDALONE_KEYS:
		if key.begins_with(pack + "@"):
			return key.get_slice("@", 1)
	return ""


## Solo play with no server: the published maps, their labels and pickability.
func _test_solo() -> void:
	print("arena — the deathmatch and gun game maps")
	print("-- solo play with no server lists the published maps")
	var solo := GSMapCatalogue.new()
	var keys := FcMaps.standalone_keys(solo)
	var _first := FcMaps.adopt_delivered(solo, keys)
	var _again := FcMaps.adopt_delivered(solo, FcMaps.standalone_keys(solo))
	_check(solo.get_map(&"gg-garage") != null and solo.get_map(&"dm-overwatch") != null,
		"gg-garage and dm-overwatch are catalogued without a server")
	_check(solo.maps.size() == FcMaps.STANDALONE_KEYS.size() and solo.maps.size() >= 6,
		"all %d published maps are listed, and a second pass keeps them" % solo.maps.size())
	_check(solo.get_map(&"gg-garage").scene_path == "res://gs_cloud/gamemann/gg-garage/%s/gg-garage.json" % _pinned("gamemann/gg-garage"),
		"gg-garage mounts at its hyphenated manifest")

	print("-- an unlinked picker lists the suggested packs by label, and a pick with no cloud fails naming it")
	var solo_rows := FcMaps.menu_rows(solo, &"", null, [])
	var solo_detail: Dictionary = {}
	for each: Dictionary in solo_rows:
		solo_detail[str(each["id"])] = str(each["detail"])
	_check(_pinned("gamemann/crackhouse") != "" and solo.get_map(&"crackhouse") != null,
		"crackhouse is a suggested pack")
	_check(_pinned("gamemann/cp-orange-x3") != "" and solo.get_map(&"cp-orange-x3") != null,
		"cp-orange-x3 is a suggested pack")
	_check(solo_detail.get("map:crackhouse", "") == "Deathmatch map", "crackhouse reads 'Deathmatch map'")
	_check(solo_detail.get("map:gg-garage", "") == "Gun game map", "gg-garage reads 'Gun game map'")
	# Footage 2026-12-17: the change-map menu read "Deathmatch map, delivered as gamemann/cp-..." for the cp maps.
	_check(solo_detail.get("map:cp-orange-x3", "") == "Control point map", "cp-orange-x3 reads 'Control point map'")
	var keyed: Array[String] = []
	for def: GSMapDef in solo.maps:
		if def.description.contains("@") or def.description.contains("gamemann/"):
			keyed.append(String(def.id))
	_check(keyed.is_empty(), "no published map's description prints its pack key (%s)" % ", ".join(keyed))
	var pick := await FcMaps.mount_delivered(solo.get_map(&"crackhouse"), GSMapLoader.new(), solo)
	_check(not pick.ok, "picking an unfetched pack with no cloud client fails")
	_check(solo.get_map(&"gg-garage") != null, "the failed pick leaves the catalogue usable")
	var surf := solo.get_map(&"surf_thriller")
	_check(surf != null and FcMaps.is_delivered(surf), "a surf map (prefixed pack file, bare id) counts as delivered")

	print("-- a pack the origin does not have (HTTP 404) says so and leaves the solo list")
	var fake := _Missing404.new()
	GSRegistry.register(GSMapLoader.CLOUD_SERVICE, fake)
	var missing := await FcMaps.mount_delivered(solo.get_map(&"crackhouse"), GSMapLoader.new(), solo)
	GSRegistry.unregister(GSMapLoader.CLOUD_SERVICE)
	_check(not missing.ok and missing.error.http_status == 404, "a 404 pack fails keeping the status")
	_check(missing.ok or missing.error.message.contains("could not fetch the map crackhouse"), "outer sentence names the map")
	_check(missing.ok or missing.error.detail.contains("not published"), "the cause says it is not published (%s)" % missing.error.detail)
	_check(solo.get_map(&"crackhouse") == null, "an unpublished map leaves the solo list")

	await _test_dead_maps()
	FcMaps.clear_dead()

	_test_published_list()

	print("-- a pack already mounted at another version (the Workshop's) is named and fetched at that version")
	var index := GSContentIndex.new()
	var _p := index.add_pack({"content_id": "gamemann/crackhouse", "version": "9.9.9", "provides": {}, "session": "solo"})
	var swapped := FcMaps.standalone_keys(GSMapCatalogue.new(), index)
	_check(swapped.has("gamemann/crackhouse@9.9.9") and not swapped.has("gamemann/crackhouse@" + _pinned("gamemann/crackhouse")),
		"the mounted version replaces the pinned one")
	var mounted_cat := GSMapCatalogue.new()
	var _m := FcMaps.adopt_delivered(mounted_cat, swapped)
	var only := _OnlyVersion.new()
	GSRegistry.register(GSMapLoader.CLOUD_SERVICE, only)
	var got := await FcMaps.mount_delivered(mounted_cat.get_map(&"crackhouse"), GSMapLoader.new(), mounted_cat)
	GSRegistry.unregister(GSMapLoader.CLOUD_SERVICE)
	_check(only.asked == PackedStringArray(["gamemann/crackhouse@9.9.9"]), "the pick asks for the mounted version (%s)" % ", ".join(only.asked))
	_check(got.ok or not got.error.message.contains("could not fetch"), "and the fetch is not what fails")

	await _test_solo_part2(solo, only)


## The published-packs list: read from the json, no cap, and a pack added to it reaches the picker rows.
func _test_published_list() -> void:
	print("-- a pack added to the published list reaches the picker rows (no list in code, no cap)")
	var path := "user://published_probe.json"
	var extra := ["gamemann/zz-newly-published@1.0.0", "gamemann/fc-surf-dm-maps-surf_zz_new@1.2.9", "gamemann/zz-excluded@1.0.0", "bad key"]
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"schema": 1, "exclude": ["zz-excluded"], "packs": FcMaps.STANDALONE_KEYS + PackedStringArray(extra)}))
	f.close()
	var read := FcMaps.published_keys(path)
	_check(read.size() == FcMaps.STANDALONE_KEYS.size() + 2, "every good key is read, the excluded and the malformed are not (%d)" % read.size())
	var fresh := GSMapCatalogue.new()
	var _adopted := FcMaps.adopt_delivered(fresh, read)
	var fresh_ids := {}
	for row: Dictionary in FcMaps.menu_rows(fresh, &"", null, []):
		fresh_ids[str(row["id"])] = true
	_check(fresh_ids.has("map:zz-newly-published") and fresh_ids.has("map:surf_zz_new") and not fresh_ids.has("map:zz-excluded"),
		"the new dm and surf packs are picker rows, the excluded one is not")
	_check(FcMaps.published_keys("user://no_such_published.json").is_empty(), "a missing list is empty and logged as an error, not a crash")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_check(FcMaps.STANDALONE_KEYS.size() >= 200, "the shipped list names every published pack (%d)" % FcMaps.STANDALONE_KEYS.size())
	# The repo behind the maps/imported_dm link, not a sibling of res://: a worktree has no sibling.
	var linked := _resolve(ProjectSettings.globalize_path("res://maps/imported_dm"))
	var lock_path := linked.get_base_dir().path_join("content.lock.json") if not linked.is_empty() else ""
	var unlisted := 0
	if lock_path.is_empty() or not FileAccess.file_exists(lock_path):
		print("  (skipped: no fc-dm-maps content.lock.json behind maps/imported_dm)")
	else:
		var lock: Variant = JSON.parse_string(FileAccess.get_file_as_string(lock_path))
		for p: Dictionary in (lock as Dictionary)["packs"]:
			if not FcMaps.STANDALONE_KEYS.has("%s@%s" % [p["id"], p["version"]]):
				unlisted += 1
	_check(unlisted == 0, "every pack in fc-dm-maps' content.lock.json is in the list (%d missing; run tools/sync_published_packs.py; skipped without the linked repo)" % unlisted)


func _test_solo_part2(solo: GSMapCatalogue, only: _OnlyVersion) -> void:
	print("-- solo: a pinned pack that 404s falls back to its latest; online (no allow_latest) keeps the exact version")
	FcMaps.clear_dead()
	var lat := _Latest.new()
	lat.have = ["1.0.9"]
	lat.latest = "1.0.9"
	var lcat := GSMapCatalogue.new()
	var _l := FcMaps.adopt_delivered(lcat, PackedStringArray(["gamemann/crackhouse@1.0.5"]))
	GSRegistry.register(GSMapLoader.CLOUD_SERVICE, lat)
	var online := await FcMaps.mount_delivered(lcat.get_map(&"crackhouse"), GSMapLoader.new(), lcat)
	_check(not online.ok and lat.asked == PackedStringArray(["gamemann/crackhouse@1.0.5"]), "online asks only the exact version (%s)" % ", ".join(lat.asked))
	FcMaps.clear_dead()
	lcat = GSMapCatalogue.new()
	var _l2 := FcMaps.adopt_delivered(lcat, PackedStringArray(["gamemann/crackhouse@1.0.5"]))
	lat.asked = PackedStringArray()
	var lm := lcat.get_map(&"crackhouse")
	var fell := await FcMaps.mount_delivered(lm, GSMapLoader.new(), lcat, true)
	_check(lat.asked == PackedStringArray(["gamemann/crackhouse@1.0.9"]), "solo asks latest.json first and fetches it (%s)" % ", ".join(lat.asked))
	_check(fell.ok or not fell.error.message.contains("could not fetch"), "the latest fetch is not what fails")
	_check(lm != null and lm.effective_content_version() == "1.0.9" and lm.scene_path.contains("/1.0.9/"), "the map now points at the latest")
	lat.have = []
	FcMaps.clear_dead()
	lcat = GSMapCatalogue.new()
	var _l3 := FcMaps.adopt_delivered(lcat, PackedStringArray(["gamemann/crackhouse@1.0.5"]))
	var none := await FcMaps.mount_delivered(lcat.get_map(&"crackhouse"), GSMapLoader.new(), lcat, true)
	GSRegistry.unregister(GSMapLoader.CLOUD_SERVICE)
	_check(not none.ok and lcat.get_map(&"crackhouse") == null, "neither pinned nor latest published: dropped from the list")

	var ffa: FcMode = FcModes.by_id(&"ffa")
	var gungame: FcMode = FcModes.by_id(&"gungame")
	var ffa_ids: Dictionary = {}
	var gg_ids: Dictionary = {}
	for each: Dictionary in FcMaps.menu_rows(solo, &"", ffa, []):
		ffa_ids[str(each["id"])] = true
	for each: Dictionary in FcMaps.menu_rows(solo, &"", gungame, []):
		gg_ids[str(each["id"])] = true
	var both := true
	for each in solo.maps:
		var def: GSMapDef = each
		var id := "map:%s" % def.id
		both = both and FcMaps.supports_mode(def, ffa) and FcMaps.supports_mode(def, gungame) \
			and ffa_ids.has(id) and gg_ids.has(id)
	_check(both, "every suggested map is playable and listed in both deathmatch and gun game, whatever its label")


## A fake CDN: 404 for crackhouse, an opaque failure (browser "Failed to fetch", status 0) for aim-forts,
## a 500 for gg-garage, a hollow pack (resolves, manifest and mesh, but not the texture it declares) for
## dm-hollowtest. Any failure drops the map from the list and is never asked for twice; the rest stay.
func _test_dead_maps() -> void:
	print("-- any fetch failure (opaque, 5xx, hollow pack) drops the map and is not retried")
	FcMaps.clear_dead()
	var hollow_dir := "res://gs_cloud/gamemann/dm-hollowtest/0.0.1"
	_write_hollow_pack(hollow_dir)
	var cat := GSMapCatalogue.new()
	var keys := FcMaps.standalone_keys(cat)
	keys.append("gamemann/dm-hollowtest@0.0.1")
	var _a := FcMaps.adopt_delivered(cat, keys)
	var cdn := _FakeCdn.new()
	GSRegistry.register(GSMapLoader.CLOUD_SERVICE, cdn)
	var before := cat.maps.size()

	for id in [&"crackhouse", &"aim-forts", &"gg-garage", &"dm-hollowtest"]:
		var def := cat.get_map(id)
		_check(def != null, "%s is listed before the pick" % id)
		var r := await FcMaps.mount_delivered(def, GSMapLoader.new(), cat, true)
		_check(not r.ok and r.error.message.contains("could not "), "%s fails with a one-line message (%s)" % [id, r.error.message if not r.ok else "ok"])
		_check(cat.get_map(id) == null, "%s leaves the list after its failure" % id)

	_check(cat.maps.size() == before - 4, "only the four dead maps left the list (%d of %d)" % [cat.maps.size(), before])
	_check(not FcImportedMaps.is_mounted(&"dm-hollowtest"), "the hollow pack is not left mounted")
	var asked := cdn.asked.size()
	var again := GSMapCatalogue.new()
	var _b := FcMaps.adopt_delivered(again, keys)
	_check(again.get_map(&"aim-forts") == null and again.get_map(&"crackhouse") == null and again.get_map(&"surf_10x_final") != null,
		"a re-adopted list does not bring the dead keys back")
	var ghost := FcMaps.delivered_def("gamemann/aim-forts@" + _pinned("gamemann/aim-forts"))
	var retry := await FcMaps.mount_delivered(ghost, GSMapLoader.new(), again)
	_check(not retry.ok and retry.error.message.contains("not retried") and cdn.asked.size() == asked,
		"a dead key is refused without asking the CDN again")
	GSRegistry.unregister(GSMapLoader.CLOUD_SERVICE)
	_remove_dir(hollow_dir)
	FcMaps.clear_dead()


func _write_hollow_pack(dir: String) -> void:
	var _m := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var doc := FileAccess.open(dir.path_join("dm-hollowtest.json"), FileAccess.WRITE)
	doc.store_string(JSON.stringify({"id": "dm-hollowtest", "kind": "arena", "surfaces": [{"texture": "wall.png"}]}))
	doc.close()
	var mesh := FileAccess.open(dir.path_join("dm-hollowtest.bin"), FileAccess.WRITE)
	mesh.store_8(0)
	mesh.close()


func _remove_dir(dir: String) -> void:
	for file in DirAccess.get_files_at(dir):
		var _r := DirAccess.remove_absolute(ProjectSettings.globalize_path(dir.path_join(file)))
	var _d := DirAccess.remove_absolute(ProjectSettings.globalize_path(dir))


func _resolve(link: String) -> String:
	var out: Array = []

	if OS.execute("readlink", ["-f", link], out) != 0 or out.is_empty():
		return ""

	return str(out[0]).strip_edges()


## A gs-cloud stand-in whose origin answers 404 for every pack.
class _Missing404 extends RefCounted:
	func ensure(_id: StringName, _version: String, _groups: Variant = null, _url: String = "") -> GSResult:
		var e := GSError.from_http(404)
		return GSResult.failure(e).wrap("Could not download the content manifest.")


## A gs-cloud stand-in that has the versions in `have`, and names `latest` as the newest.
class _Latest extends RefCounted:
	var have: Array = []
	var latest := ""
	var asked := PackedStringArray()

	func latest_version(_id: String) -> String:
		return latest

	func ensure(id: StringName, version: String, _groups: Variant = null, _url: String = "") -> GSResult:
		asked.append("%s@%s" % [id, version])
		if have.has(version):
			return GSResult.success("res://gs_cloud/%s/%s" % [id, version])
		return GSResult.failure(GSError.from_http(404))


## A gs-cloud stand-in that has only 9.9.9 (as if mounted) and answers 404 for any other version.
class _OnlyVersion extends RefCounted:
	var asked := PackedStringArray()

	func ensure(id: StringName, version: String, _groups: Variant = null, _url: String = "") -> GSResult:
		asked.append("%s@%s" % [id, version])
		if version == "9.9.9":
			return GSResult.success("res://gs_cloud/%s/%s" % [id, version])
		return GSResult.failure(GSError.from_http(404))


## Per-key origin: 404 / opaque (status 0) / 500 / hollow (success, pack written by the test).
class _FakeCdn extends RefCounted:
	var asked := PackedStringArray()

	func latest_version(_id: String) -> String:
		return ""

	func ensure(id: StringName, version: String, _groups: Variant = null, _url: String = "") -> GSResult:
		asked.append("%s@%s" % [id, version])
		match String(id).get_file():
			"crackhouse":
				return GSResult.failure(GSError.from_http(404)).wrap("Could not download the content manifest.")
			"aim-forts":
				return GSResult.fail(GSError.CODE_IO, "Failed to fetch")
			"gg-garage":
				return GSResult.failure(GSError.from_http(500)).wrap("Could not download the content manifest.")
		return GSResult.success("res://gs_cloud/%s/%s" % [id, version])

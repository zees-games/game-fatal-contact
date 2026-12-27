extends GSGameCheckSuite

const Roles := preload("../game/fc_weapon_roles.gd")
const Packs := preload("../game/fc_weapon_packs.gd")
const FcContent := preload("../game/fc_content.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcKnifeEvents := preload("../game/fc_knife_events.gd")

## An extra weapon pack is opt-in: a linked folder alone adds nothing, a subscribed pack joins from its own prefix, and a
## client ends on its server's list or is told why not. Against a fixture [GSContentIndex], never the shared one.
##
## [codeblock]
## ./game.sh --no-parse test headless_weapon_packs
## [/codeblock]

const SECTIONS := 8
const DIR := "user://weapon_pack_fixture/"
const FOLDER := "fixture_guns"
const GUN := &"fixture_gun"
const WW2 := "fc_weapons_ww2"
const WW2_PREFIX := "res://dot_cloud/fixture/ww2/1.0.0/"
const PROVIDER := """extends RefCounted
static func weapon_defs(types: Dictionary = {}) -> Array[GSWeaponDef]:
	var def: GSWeaponDef = load("res://addons/fc_weapons/aw_weapon_pack.gd").rifle(types)
	def.id = &"fixture_gun"
	return [def]
"""

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact — weapon packs")
	DirAccess.make_dir_recursive_absolute(DIR + "addons/" + FOLDER)
	FileAccess.open(DIR + "addons/" + FOLDER + "/spawn_provider.gd", FileAccess.WRITE).store_string(PROVIDER)
	_test_default()
	_test_subscribed()
	_test_follow()
	_test_wire()
	_test_ww2()
	_test_held_while_connected()
	_test_limited_to_servers()
	_test_pool_stand_in()
	Packs.index = null
	Roles.force_packs = []
	Roles.unfollow()
	Roles.clear()
	_report_sections(_entered, _completed, SECTIONS)


func _fresh() -> GSContentIndex:
	Roles.unfollow()
	Roles.force_packs = []
	Packs.index = GSContentIndex.new()
	Roles.clear()
	return Packs.index


func _mount(index: GSContentIndex, id: String, prefix: String, kind: String = "weapon", script: String = "") -> void:
	var entry := {"kind": kind, "id": String(GUN), "name": "Fixture Gun"}
	if script != "":
		entry["script"] = script
	index.add_pack({
		"content_id": id, "version": "1.0.0", "prefix": prefix, "session": GSContentIndex.SESSION_SOLO, "source": &"subscription",
		"provides": {"schema": 1, "title": "Fixture Guns", "kinds": [kind], "runs_code": true,
			"entries": [entry]},
	})


func _test_default() -> void:
	_entered += 1
	_fresh()
	Roles.scan()
	_check(Roles.packs == PackedStringArray(["fc_weapons"]), "only the game's own pack is on by default", str(Roles.packs))
	var extra := Roles.wire_ids().filter(func(id: StringName) -> bool: return String(id).begins_with("ww2_"))
	_check(extra.is_empty() and not Roles.wire_ids().has(GUN), "and no other pack's weapon has a number", str(extra))
	_check(not FcContent.weapon_table().has(&"ww2_mp40"), "the WW2 set is off, linked (%s) or not" % ResourceLoader.exists("res://addons/%s/spawn_provider.gd" % WW2))
	_completed += 1


func _test_subscribed() -> void:
	_entered += 1
	var index := _fresh()
	Roles.ensure()
	var before := Roles.generation
	_mount(index, "fixture/skins", DIR, "skin")
	Roles.ensure()
	_check(Roles.generation == before, "a pack that offers no weapons changes nothing")
	_mount(index, "fixture/guns", DIR)
	Roles.ensure()
	_check(Roles.packs == PackedStringArray(["fc_weapons", FOLDER]), "a subscribed pack joins without a config line", str(Roles.packs))
	_check(FcContent.weapon_table().has(GUN) and FcContent.weapon_at(FcContent.weapon_index(GUN)) == GUN, "its gun is in the catalogue and has a number")
	index.set_session(GSContentIndex.SESSION_ONLINE)
	Roles.ensure()
	_check(not Roles.packs.has(FOLDER) and not FcContent.weapon_table().has(GUN), "an online session does not see it")
	index.set_session(GSContentIndex.SESSION_SOLO)
	Roles.ensure()
	_check(FcContent.weapon_table().has(GUN), "back in solo it is there again")
	Roles.force_packs = ["not_installed"]
	Roles.scan()
	_check(Roles.packs == PackedStringArray(["fc_weapons"]), "a forced set is exactly that set")
	_completed += 1


func _test_follow() -> void:
	_entered += 1
	var index := _fresh()
	Roles.ensure()
	var own_sum := Packs.sum(Roles.wire_ids())
	_mount(index, "fixture/guns", DIR)
	Roles.ensure()
	var with_gun := Packs.sum(Roles.wire_ids())
	var both := Roles.packs.duplicate()
	_check(both.has(FOLDER) and with_gun != own_sum, "the subscribed gun changes the list")
	_check(Roles.follow(both, with_gun) == "", "the same packs and list agree")
	_check(Roles.follow(both, with_gun + 1) != "", "a list that differs is refused")
	var own := PackedStringArray(["fc_weapons"])
	_check(Roles.follow(own, own_sum) == "" and not Roles.packs.has(FOLDER), "a server without the pack turns it off here")
	var why := Roles.follow(PackedStringArray(["fc_weapons", "not_installed"]), 1)
	_check(why.contains("not_installed"), "a pack this machine lacks is named", why)
	Roles.unfollow()
	Roles.ensure()
	_check(Roles.packs == both, "leaving gives this machine's own choice back", str(Roles.packs))
	_completed += 1


func _test_wire() -> void:
	_entered += 1
	var ids := AwWeaponIds.all()
	var packs := PackedStringArray(["fc_weapons", FOLDER])
	var reader := GSNetReader.new(Packs.write(packs, ids))
	_check(reader.read_varint() == FcKnifeEvents.More.WEAPON_PACKS, "the event names its sub-kind")
	var told := Packs.read(reader)
	_check(bool(told["ok"]) and told["packs"] == packs and int(told["sum"]) == Packs.sum(ids), "the packs and the sum survive the wire")
	var turned := ids.duplicate()
	turned.reverse()
	_check(Packs.sum(turned) != Packs.sum(ids), "another order is another sum")
	var cut := GSNetReader.new(Packs.write(packs, ids).slice(0, 6))
	var _kind := cut.read_varint()
	_check(not bool(Packs.read(cut)["ok"]), "a cut event is not taken")
	_completed += 1


## The real pack's scripts mounted where a subscription lands: nothing in them may point back at `res://addons/fc_weapons_ww2`.
func _test_ww2() -> void:
	_entered += 1
	var linked := "res://addons/" + WW2
	if not ResourceLoader.exists(linked + "/spawn_provider.gd"):
		print("  skip  %s is not linked" % WW2)
		_completed += 1
		return
	var pck := ProjectSettings.globalize_path(DIR + "ww2.pck")
	var packer := PCKPacker.new()
	packer.pck_start(pck)
	for folder: String in ["", "/weapons", "/attachments"]:
		for file: String in DirAccess.get_files_at(linked + folder):
			if file.ends_with(".gd"):
				packer.add_file(WW2_PREFIX + "addons/" + WW2 + folder + "/" + file, ProjectSettings.globalize_path(linked + folder + "/" + file))
	packer.flush()
	_check(ProjectSettings.load_resource_pack(pck, false), "the pack mounts")
	var listed := AwPackScan.provider_dirs(WW2_PREFIX + "addons", Roles.PROVIDER)
	_check(WW2 in listed, "a pack that names no script is found by listing", str(listed))
	var index := _fresh()
	Roles.ensure()
	var own_count := Roles.pack_ids.size()
	_mount(index, "fixture/ww2", WW2_PREFIX, "weapon", "addons/%s/spawn_provider.gd" % WW2)
	Roles.ensure()
	_check(Roles.packs == PackedStringArray(["fc_weapons", WW2]), "it registers from its prefix", str(Roles.packs))
	_check(Roles.wire_ids().size() <= Roles.MAX_WIRE_IDS, "every weapon has a number: %d" % Roles.wire_ids().size())
	_check(Roles.MAX_WIRE_IDS == 2 * FcContent.CARRY_WIRE_BITS, "the limit is the two carry words")
	var unnumbered := PackedStringArray()
	for def in AwWeaponCatalogue.weapons(AwWeaponDamage.table()):
		if Roles.wire_index(def.id) < 0:
			unnumbered.append(String(def.id))
	_check(unnumbered.is_empty(), "no weapon is left out for want of a number", ", ".join(unnumbered))
	var home := WW2_PREFIX + "addons/" + WW2
	var provider := load(home + "/spawn_provider.gd") as GDScript
	var rows: Dictionary = provider.call(&"art_rows")
	var text := var_to_str(rows)
	_check(rows.size() > 0 and rows.size() == Roles.pack_ids.size() - own_count, "a row of art for each: %d" % rows.size())
	_check(text.contains(home + "/assets/models/") and not text.contains(linked + "/") and not text.contains("\"assets/"), "every model path is under the prefix")
	var sounds := load(home + "/ww2_sounds.gd") as GDScript
	_check(str(sounds.call(&"dir_of", &"ww2_mp40")) == home + "/assets/sounds/ww2_mp40/", "and the sounds")
	var parts := load(home + "/ww2_attachments.gd") as GDScript
	_check(str(parts.call(&"model_path", &"ww2_m84_scope")).begins_with(home), "and the attachments")
	_completed += 1


## A pack that mounts while a server runs or a client is on one changes neither list: the numbers were agreed at sign-on.
func _test_held_while_connected() -> void:
	_entered += 1
	var own := PackedStringArray(["fc_weapons"])
	var index := _fresh()
	Roles.ensure()
	var own_sum := Packs.sum(Roles.wire_ids())
	_check(Roles.follow(own, own_sum) == "", "client and server agree from the start")
	_mount(index, "fixture/guns", DIR)
	Roles.ensure()
	_check(Roles.packs == own and Packs.sum(Roles.wire_ids()) == own_sum, "a pack subscribed to while connected waits", str(Roles.packs))
	Roles.unfollow()
	Roles.ensure()
	_check(Roles.packs.has(FOLDER), "and joins after leaving", str(Roles.packs))
	index = _fresh()
	Roles.serve()
	_mount(index, "fixture/guns", DIR)
	Roles.ensure()
	_check(Roles.packs == own and Packs.sum(Roles.wire_ids()) == own_sum, "a running server keeps its list", str(Roles.packs))
	Roles.unfollow()
	Roles.ensure()
	_check(Roles.packs == own, "also when a client in its process starts a session", str(Roles.packs))
	Roles.stop_serving()
	Roles.ensure()
	_check(Roles.packs.has(FOLDER), "and lets go when it stops", str(Roles.packs))
	_completed += 1


## "Only these servers" is off in solo, whatever the switch says. The store has one fixed path, so the
## machine's own file is moved aside and put back.
func _test_limited_to_servers() -> void:
	_entered += 1
	const Set := Roles.WeaponSet
	var store: GDScript = load(Set.STORE_SCRIPT) if ResourceLoader.exists(Set.STORE_SCRIPT) else null
	if store == null or not store.has_method(&"on_for_server"):
		print("  skip  this gs-core has no per-server choice")
		_completed += 1
		return
	var _index := _fresh()
	var file: String = store.get_script_constant_map()["PATH"]
	var had := FileAccess.file_exists(file)
	var aside := file + ".suite_aside"
	if had:
		DirAccess.rename_absolute(file, aside)
	var only := {"mode": "only", "list": [{"key": "fixture:1", "name": "Fixture", "from_server": false}]}
	store.call("apply_account", Set.GAME, Set.WW2_ITEM, {}, true, 1, file, null)
	_check(Set.choice(false, true) == {"modern": true, "ww2": true}, "on everywhere is on in solo")
	store.call("apply_account", Set.GAME, Set.WW2_ITEM, {}, true, 2, file, only)
	_check(Set.choice(false, true) == {"modern": true, "ww2": false}, "kept to one server it is off in solo")
	store.call("apply_account", Set.GAME, Set.WW2_ITEM, {}, true, 3, file, null)
	store.call("apply_account", Set.GAME, Set.MODERN_ITEM, {}, true, 1, file, only)
	_check(Set.choice(false, true) == {"modern": false, "ww2": true}, "and so is modern")
	DirAccess.remove_absolute(file)
	if had:
		DirAccess.rename_absolute(aside, file)
	_completed += 1


## A mode that names a gun the set took out of play hands out its stand-in, not an empty hand.
func _test_pool_stand_in() -> void:
	_entered += 1
	var _index := _fresh()
	Roles.ensure()
	var mode: Resource = FcMode.free_for_all()
	mode.weapon_pool = PackedStringArray(["rifle", "pistol"])
	Roles.hidden[&"rifle"] = &"smg"
	_check(mode.pool_ids(FcContent.weapon_catalogue()) == ([&"smg", &"pistol"] as Array[StringName]), "the pool takes the stand-in", str(mode.pool_ids(FcContent.weapon_catalogue())))
	Roles.clear()
	_completed += 1
